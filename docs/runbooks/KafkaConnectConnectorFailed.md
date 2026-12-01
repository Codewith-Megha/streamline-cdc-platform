# KafkaConnectConnectorFailed

**Meaning:** `orders-postgres-source` (Debezium) or `orders-s3-sink` (Aiven S3),
or one of their tasks, is in state FAILED. Changes stop at that hop.

## Diagnose
```bash
kubectl --context kind-streamline -n streaming get kafkaconnectors
```
```bash
kubectl --context kind-streamline -n streaming get kafkaconnector <name> -o jsonpath='{.status.connectorStatus}' | jq
```
The `trace` field holds the Java stack trace. Common causes:
- **Source:** Postgres unreachable or restarted (see [PostgresDown](PostgresDown.md)), or the
  replication slot was dropped (`replication slot ... does not exist`).
- **Sink:** S3 errors (`403`, `connection refused`). Check SeaweedFS and the
  `storage/s3-kafka-connect` Secret.

## Mitigate
Connectors have `autoRestart` enabled and retry with backoff. To restart now:
```bash
kubectl --context kind-streamline -n streaming annotate kafkaconnector <name> strimzi.io/restart=true --overwrite
```
If the source lost its slot, Debezium must re-snapshot. That is safe for this
table (it emits `op: r` events), but expect a burst of objects in S3.
