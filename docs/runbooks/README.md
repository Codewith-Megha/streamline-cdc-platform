# Runbooks

One runbook per alert. Every alert's `runbook_url` annotation links to the
matching file here, so it shows up in Alertmanager, Grafana and Discord/Slack.

| Alert | Severity | Runbook |
|---|---|---|
| CDCFreshnessErrorBudgetBurn | critical (1h, 6h) / warning (1d, 3d) | [CDCFreshnessErrorBudgetBurn](CDCFreshnessErrorBudgetBurn.md) |
| CDCProberDown | warning | [CDCProberDown](CDCProberDown.md) |
| KafkaConnectConnectorFailed | critical | [KafkaConnectConnectorFailed](KafkaConnectConnectorFailed.md) |
| DebeziumStreamingLagHigh | warning | [DebeziumStreamingLagHigh](DebeziumStreamingLagHigh.md) |
| S3SinkConsumerLagHigh | warning | [S3SinkConsumerLagHigh](S3SinkConsumerLagHigh.md) |
| KafkaUnderReplicatedPartitions | warning | [KafkaUnderReplicatedPartitions](KafkaUnderReplicatedPartitions.md) |
| PostgresDown | critical | [PostgresDown](PostgresDown.md) |
| PostgresReplicationSlotWALHigh | warning | [PostgresReplicationSlotWALHigh](PostgresReplicationSlotWALHigh.md) |
| OrdersAPIHighErrorRate | critical | [OrdersAPIHighErrorRate](OrdersAPIHighErrorRate.md) |

**Where to look first:** the Grafana dashboard **CDC pipeline & freshness SLO**
(http://127.0.0.1:3000, folder *Streamline*). Its second row shows each hop
(Postgres → Debezium → Kafka → S3 sink), so you can see where changes stop.

Commands assume the kind context: `kubectl --context kind-streamline`.
