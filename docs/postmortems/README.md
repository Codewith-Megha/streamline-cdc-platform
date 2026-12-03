# Postmortems

Blameless postmortems written from real failure-injection runs (Phase 6): the
Chaos Mesh experiments (`make chaos`) and the destructive DR drill
(`make dr-test`). Every number in a postmortem comes from that run's logs,
reports or metrics.

| Date | Postmortem | Found by |
|---|---|---|
| 2026-12-03 | [CDC silently skipped every change after a Postgres restore](2026-12-03-cdc-skipped-changes-after-restore.md) | DR drill (namespace deleted and restored) |

The chaos experiments themselves did not cause an incident. Their reports are
in [`chaos/reports/`](../../chaos/reports/); the one finding worth acting on
(a Connect worker kill stalls CDC for ~45 s with no alert, because the stall
stays under the 60 s SLO) is in the README's results.
