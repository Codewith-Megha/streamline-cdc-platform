# 0005 — Strimzi for Kafka, in KRaft mode with three dual-role nodes

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
The CDC pipeline needs Kafka plus Kafka Connect, run the way a platform team
would run them on Kubernetes: declaratively, upgradable, with topics and
connectors as code. The laptop budget is about 10 GB for the whole cluster
(16 GB host).

Options: Strimzi (CNCF), Bitnami Kafka chart, Confluent for Kubernetes,
Redpanda.

## Decision
Use **Strimzi 1.3.1** (operator installed by Argo CD from its OCI Helm chart)
running **Kafka 4.3.2 in KRaft mode**:

- One `KafkaNodePool` of **3 nodes, each controller + broker**.
- `default.replication.factor=3`, `min.insync.replicas=2`, so one node can
  be lost without losing acknowledged writes.
- `auto.create.topics.enable=false`. Topics are `KafkaTopic` resources in git.
- Kafka Connect and its connectors are `KafkaConnect` / `KafkaConnector`
  resources reconciled by the operator, not REST calls.
- 384 MiB heap and a 1 GiB limit per node.

## Consequences
- **+** Everything is declarative and synced by Argo CD, including topics and
  connectors.
- **+** It's open source (Apache-2.0, CNCF); the Confluent operator and its
  licences are not needed.
- **+** Real replication semantics, so the Phase 6 chaos test "kill a broker"
  means something.
- **−** Dual-role nodes are not recommended in production. There, controllers
  and brokers are separate pools.
- **−** Three JVMs cost about 2.5 GiB. The 8 GB lite profile (Phase 5) will
  use one node and replication factor 1.
- Redpanda is lighter, but it is not Kafka, and Debezium/Kafka Connect would
  still need a JVM.
