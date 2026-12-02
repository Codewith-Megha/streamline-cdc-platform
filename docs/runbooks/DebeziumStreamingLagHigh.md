# DebeziumStreamingLagHigh

**Meaning:** Debezium's last processed change is more than 30 s behind its
commit time in Postgres (`MilliSecondsBehindSource`).

## Diagnose
- Is the Connect worker under pressure (CPU throttling, GC)?
  ```bash
  kubectl --context kind-streamline -n streaming top pod cdc-connect-0
  ```
  ```bash
  kubectl --context kind-streamline -n streaming logs cdc-connect-0 --tail=50
  ```
- Is Kafka accepting writes? Check *Kafka replication health* on the dashboard and
  [KafkaUnderReplicatedPartitions](KafkaUnderReplicatedPartitions.md). With fewer
  than 2 in-sync replicas, produces fail.
- A large transaction or bulk load in Postgres shows up as a spike that drains by itself.

## Mitigate
Transient spikes need nothing. If it is sustained, give Kafka Connect more CPU or
memory (`gitops/workloads/kafka-connect/base/connect.yaml`) and watch
[PostgresReplicationSlotWALHigh](PostgresReplicationSlotWALHigh.md): the WAL
grows while Debezium is behind.
