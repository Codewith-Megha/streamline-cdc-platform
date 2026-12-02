# 0012 — KEDA: scale the CDC consumer on Kafka consumer-group lag

- **Status:** Accepted
- **Date:** 2026-12-02

## Context
Downstream consumers of the change stream see bursts, for example a bulk
import or a sale. CPU is a poor scaling signal for a Kafka consumer: a
consumer that waits on I/O or a slow dependency can be far behind while its
CPU is low. The signal that matters is **how far behind the topic the group
is**. More consumers than partitions add nothing; the extra ones sit idle.

## Decision
- A new workload, **orders-consumer** (in the orders-api image and chart),
  consumes `cdc.public.orders` as group `orders-consumer`.
  - It has a fixed simulated cost per event (50 ms, about 20 events/s per
    replica), so throughput per replica is predictable.
  - Offsets are stored only after processing (at least once).
  - It leaves the group cleanly on SIGTERM.
- **KEDA 2.21.1** with the built-in `kafka` scaler reads the group's lag
  directly from the brokers:

| Setting | Value | Why |
|---|---|---|
| `lagThreshold` | 100 | target records of lag per replica: replicas = ceil(lag / 100) |
| `minReplicaCount` / `maxReplicaCount` | 1 / 3 | the topic has 3 partitions; `allowIdleConsumers: false` |
| `pollingInterval` | 10 s | how often KEDA checks lag |
| scale-down | 60 s stabilisation, then 1 pod per 30 s | no flapping while a backlog drains |

- The Deployment has no `replicas` field, so Argo CD and KEDA's HPA don't
  fight over it.
- `make scale-demo` runs a time-boxed burst Job (same signed image, 40
  orders/s for 180 s) and prints lag and replicas until the consumer is back
  at 1.

## Consequences
- **+** It scales on the cause (backlog), not a symptom (CPU). The metric
  comes straight from Kafka, so no Prometheus is needed, and it also works in
  the lite profile.
- **+** The partition count caps parallelism. Scaling further would need more
  partitions, which is a capacity decision made in `topics.yaml`.
- **−** KEDA adds three pods: operator, metrics API server and admission
  webhooks.
- **−** Lag in *records* is a proxy for lag in *time*. The consumer exports
  `orders_consumer_event_age_seconds` if a time-based target is needed later
  (via KEDA's Prometheus scaler).

Measured: see "Results" in the README (`make scale-demo`).
