# PostgresDown

**Meaning:** the `orders-db` instance is not reporting through its exporter.
orders-api cannot write and no changes are captured.

## Diagnose
```bash
kubectl --context kind-streamline -n orders get cluster orders-db
```
```bash
kubectl --context kind-streamline -n orders get pods -l cnpg.io/cluster=orders-db
```
```bash
kubectl --context kind-streamline -n orders logs orders-db-1 --tail=50
```
```bash
kubectl --context kind-streamline -n cnpg-system logs deploy/cnpg-operator-cloudnative-pg --tail=50
```
Look for a full volume (`No space left on device`), OOMKilled, or a pod stuck Pending.

## Mitigate
CloudNativePG restarts the instance. With a single instance (laptop setup)
there is no failover; production runs 3 instances. When it is back, Debezium
resumes from its replication slot; check [KafkaConnectConnectorFailed](KafkaConnectConnectorFailed.md).
