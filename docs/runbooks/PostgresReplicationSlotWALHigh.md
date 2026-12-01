# PostgresReplicationSlotWALHigh

**Meaning:** the replication slot `debezium_orders` is holding more than 512 MiB of
WAL, because its reader (Debezium) is behind or stopped. At 1 GiB
(`max_slot_wal_keep_size`) Postgres **invalidates the slot** to protect its disk,
and Debezium has to re-snapshot.

## Diagnose
```bash
kubectl --context kind-streamline -n orders exec orders-db-1 -c postgres -- psql -U postgres -d orders -c \
  "select slot_name, active, wal_status, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) as retained from pg_replication_slots;"
```
- `active = f`: Debezium is not connected. See [KafkaConnectConnectorFailed](KafkaConnectConnectorFailed.md).
- `active = t` but growing: Debezium is slow. See [DebeziumStreamingLagHigh](DebeziumStreamingLagHigh.md).

## Mitigate
Get Debezium reading again, before the 1 GiB limit. If the slot is already
`lost`, delete the source connector's offsets and let it re-snapshot (Strimzi:
remove and re-add the KafkaConnector, or use `alterOffsets`).
