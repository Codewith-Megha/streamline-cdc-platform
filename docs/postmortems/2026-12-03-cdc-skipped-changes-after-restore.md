# Postmortem: CDC silently skipped every change after a Postgres restore

- **Date:** 2026-12-03
- **Status:** Resolved (fix verified by a full drill, see "Verification")
- **Environment:** local kind cluster, full profile, branch `claude/phase-6-reliability`
- **Found by:** `make dr-test`, the scripted disaster-recovery drill (ADR 0015)
- **Blameless:** this is about the design, not the people or the code author

## Summary
The DR drill injects a real failure: it backs up the `orders` namespace, deletes
the whole namespace while the load generator is writing, and restores it with
Velero. The restore itself looked like a success. Every order from the backup
came back, orders-api served again 44.7 s after the restore started, and Argo CD
reported every app Synced/Healthy.

But the CDC pipeline had stopped delivering. **Every order written after the
restore was missing from the S3 bucket.** No connector was failed, no task was
restarting, and no alert fired. Debezium was RUNNING and simply skipped the
changes. The drill caught it only because its last step inserts an order and
waits for it to appear in S3.

A second, related problem showed up in the same run: the restored database
**reissued order ids** that had already been published to S3 for orders lost in
the disaster. Downstream, two different orders had the same id.

## Impact
This is a drill on a local cluster, so no users were affected. Had it been
production:

- **Silent data loss downstream.** Every change after the restore was dropped
  until Postgres had written about 16 MB of new WAL (the gap between the
  stored offset and the restored slot, below). At drill load that is the whole
  observation window. With low write traffic it could have been hours.
- **Corrupt downstream data.** Orders with a reused id overwrite or duplicate
  the events for the lost orders in any consumer keyed by id.
- **Detection gap.** The freshness SLO (`cdc-prober`) did not catch it during
  the window: the prober only measures inserts that *do* arrive, and the
  connector reported healthy.

## Timeline (drill run 3)
Times are relative to the start of the restore, taken from the drill's log.

| Time | Event |
|---|---|
| backup | Postgres fenced, Velero backup in 15.2 s (167 MB of pgdata), unfenced after 45.3 s of write downtime |
| backup + 30 s | `orders` namespace deleted while writes continue. Orders written in those 30 s are in Kafka and S3 but not in the backup. Deletion takes 218.8 s |
| 0 s | Velero restore starts |
| +15.7 s | Restore completed (objects and volume data) |
| +44.7 s | orders-api ready and accepting writes (**RTO**). All 1,974 backed-up orders are present |
| later | Argo CD auto-sync resumed, every app Synced/Healthy |
| later | Drill's CDC check: insert an order, wait for it in `s3://cdc-events`. **Times out**, drill fails |
| investigation | Debezium is RUNNING, resuming from LSN `0/8014978`; the restored slot `debezium_orders` is at `0/7038B58` |

## Root cause
Debezium keeps two copies of its position in the WAL:

1. its **offset**, stored in Kafka (`connect-offsets` topic), outside the
   namespace that was restored;
2. the **replication slot's** `confirmed_flush_lsn`, stored in Postgres, which
   the restore rolled back to the moment of the backup.

After the restore, the offset was ahead of the slot by 16,629,280 bytes of WAL
(`0/8014978` vs `0/7038B58`). The restored database writes new WAL starting
near the slot's position. Debezium resumes from the offset and filters out
every change whose LSN is below it, as "already processed". Those changes were
never processed: they are new writes that happen to reuse LSNs from a timeline
that no longer exists.

The id reuse has the same shape. The `orders.id` sequence was restored with the
backup, so it handed out ids again that had been used after the backup and
were already published downstream (from 1975 in run 3).

### Why the safeguards did not catch it
- **Debezium's `offset.mismatch.strategy`.** The first fix attempt (run 4) set
  it to `trust_slot`. That strategy only moves the offset *forward* when the
  slot is ahead. Here the slot was *behind*. Run 4 failed the same way: offset
  `0/A00AEE8`, slot `0/900D240`, a gap of 16,768,168 bytes.
- **Health checks** look at connector and task state, which were RUNNING.
- **The restore checks** compared Postgres with the backup. Both were right.
  The broken part was the link between Postgres and Kafka.

## Fix
`scripts/dr-test.sh` now treats the restored database as a new timeline before
any writer is started:

1. Scale orders-api and the load generator to 0 replicas, then unfence the
   restored database.
2. **Rewind the CDC offset to the restored slot** (`rewind_cdc_to_slot`):
   stop the KafkaConnector (`spec.state: stopped`), read its offset with
   Strimzi's `listOffsets`, set `lsn`, `lsn_commit` and `lsn_proc` to the slot's
   `confirmed_flush_lsn`, write it back with `alterOffsets`, and start the
   connector again.
3. **Move the id sequence past every id already published**: read the highest
   order id from the newest objects in `s3://cdc-events`, and `setval` the
   sequence above it.
4. Scale the writers back up.

The ineffective `offset.mismatch.strategy: trust_slot` was removed from the
connector. Its config now carries a comment that points to this postmortem.

## Verification
Drill run 5 with the fix ([report](../dr/20261203T101317Z-dr-test.md)) passed every check:

| Check | Result |
|---|---|
| Offset vs restored slot before the rewind | `0/C00BE38` vs `0/B00F120` (16,764,184 bytes apart: the same gap as runs 3 and 4) |
| Rewind (stop connector, alter offset, start) | 7.6 s, while writers were stopped |
| RTO (restore started → orders-api serving) | 36.8 s, including the rewind |
| Orders from before the backup | all 3,412 restored |
| Order ids | restored max 3481; highest id already in S3 3549; new ids start at 3550, so none is reused |
| Insert after the restore → object in S3 | **6.3 s** (it never arrived in runs 3 and 4) |

## What went well
- The drill checks outcomes end to end (insert → S3) instead of trusting exit
  codes and "Healthy". Every earlier step reported success.
- Strimzi's offset management let the fix stay declarative and scripted, with
  no hand-written messages to the `connect-offsets` topic.

## What went badly
- The first fix was based on the name of a config option, not on how it
  behaves. One drill run was spent proving it wrong.
- There is no alert for "the connector is RUNNING but the slot does not move
  while the database is being written to".

## Action items
| Action | Status |
|---|---|
| Rewind the Debezium offset to the restored slot in the DR procedure | Done (`rewind_cdc_to_slot`) |
| Move the id sequence past the highest published id after a restore | Done |
| Fail the drill if an insert after the restore does not reach S3 | Done (existed, it found this) |
| Remove `offset.mismatch.strategy: trust_slot` | Done |
| Alert when Postgres is taking writes but the CDC position has not moved for N minutes | Open (Phase 7 candidate) |
| In production: restore into a new database with a new slot and a fresh Debezium snapshot (new `topic.prefix` or a signal-table snapshot), instead of reusing the old offset | Open (documented in ADR 0015) |
