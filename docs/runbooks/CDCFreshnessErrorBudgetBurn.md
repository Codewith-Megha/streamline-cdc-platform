# CDCFreshnessErrorBudgetBurn

**SLO:** 99% of database changes are visible in `s3://cdc-events` within 60 s.
**SLI:** the cdc-prober creates an order every 15 s and times how long until its
change event appears in S3. Probes slower than 60 s, or never seen (120 s
timeout), use up the 1% error budget.

| `window` label | Burn rate | Severity | Means |
|---|---|---|---|
| 1h (with 5m) | 14.4× | critical | ~2% of a month's budget gone in an hour: a hard outage |
| 6h (with 30m) | 6× | critical | a sustained partial outage |
| 1d (with 2h) | 3× | warning | chronic slowness; fix this week |
| 3d (with 6h) | 1× | warning | on track to spend the whole budget |

## Impact
Downstream consumers of the bucket (analytics, audit) see stale or missing data.
orders-api itself may be fine; this alert is about freshness, not writes.

## Diagnose
1. Open the **CDC pipeline & freshness SLO** dashboard and find the first hop that is unhealthy:
   - *Debezium: behind Postgres* rising → see [DebeziumStreamingLagHigh](DebeziumStreamingLagHigh.md)
   - *Connector state* not `running` → [KafkaConnectConnectorFailed](KafkaConnectConnectorFailed.md)
   - *S3 sink lag* rising → [S3SinkConsumerLagHigh](S3SinkConsumerLagHigh.md)
   - *Kafka replication health* > 0 → [KafkaUnderReplicatedPartitions](KafkaUnderReplicatedPartitions.md)
2. Check the prober's own view:
   ```bash
   kubectl --context kind-streamline -n storage logs deploy/cdc-prober --tail=20
   ```
   `timed out` lines mean changes are not arriving. `S3 poll failed` means the
   prober cannot read the bucket (check SeaweedFS below).
3. Is the object store up?
   ```bash
   kubectl --context kind-streamline -n storage get pods -l app.kubernetes.io/name=seaweedfs
   ```
   ```bash
   curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8333/healthz
   ```
4. Numbers for the incident notes:
   ```bash
   WINDOW=1h make slo
   ```

## Mitigate
Fix the failing hop (linked runbooks). Kafka retains the change events for 3
days, so once the sink recovers it catches up on its own; no data is lost
unless the Debezium replication slot was dropped (see
[PostgresReplicationSlotWALHigh](PostgresReplicationSlotWALHigh.md)).

## Resolves when
The short window (5m/30m/2h/6h) error ratio falls back under the threshold:
minutes after the pipeline recovers for the paging alerts.
