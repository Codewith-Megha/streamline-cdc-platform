# Chaos run: kafka-broker-kill

- Run `chaos-20261203T093850Z`, 2026-12-03 09:38:51 UTC, commit `a0fef52`, profile `full`
- Fault: `PodChaos` on `streaming/strimzi.io/cluster=cdc,strimzi.io/pool-name=dual` (chaos/kafka-broker-kill.yaml), injected at T0, removed at T0+244 s; baseline started at T0-60 s
- Experiment: Kill one of the three Kafka nodes (KRaft broker + controller) without a graceful shutdown, as if its node had crashed. Hypothesis: replication factor 3 with min.insync.replicas 2 keeps every partition writable; Debezium and the S3 sink reconnect to the new leaders, no change event is lost, and CDC freshness stays within the 60 s SLO.

## Summary

| Measure | Value |
|---|---|
| Probe orders sent | 60 (60 accepted by the API, 0 failed) |
| Accepted probes lost (never reached S3) | 0 |
| Freshness before the fault (p50 / max) | 6.1 s / 8.8 s |
| Freshness after T0 (max) | 8.4 s |
| Probes over the 60 s SLO threshold | 0 of 48 sent after T0 |
| Back within the baseline band (max + 5 s) | no degradation beyond the baseline band |
| Target pods | first not ready +2 s, all ready again +23 s; 0 container restart(s) |
| Alerts that started firing | none |
| Alerts already firing before T0 | NodeClockNotSynchronising, PrometheusOperatorRejectedResources, Watchdog |
| orders-api: slowest probe request | 0.02 s |

## Timeline

Offsets are from T0 (fault injected). Freshness = probe order sent through the API until the S3 object holding its change event was written (1 s resolution).

| Sent | API | API time | Freshness |
|---:|---|---:|---:|
| -60 s | 201 | 0.01 s | 9 s |
| -55 s | 201 | 0.01 s | 4 s |
| -50 s | 201 | 0.01 s | 9 s |
| -45 s | 201 | 0.01 s | 4 s |
| -40 s | 201 | 0.00 s | 9 s |
| -35 s | 201 | 0.01 s | 4 s |
| -30 s | 201 | 0.00 s | 9 s |
| -25 s | 201 | 0.01 s | 4 s |
| -20 s | 201 | 0.00 s | 9 s |
| -15 s | 201 | 0.01 s | 4 s |
| -10 s | 201 | 0.01 s | 8 s |
| -5 s | 201 | 0.01 s | 3 s |
| +0 s | 201 | 0.02 s | 8 s |
| +5 s | 201 | 0.01 s | 3 s |
| +11 s | 201 | 0.01 s | 8 s |
| +16 s | 201 | 0.01 s | 3 s |
| +21 s | 201 | 0.01 s | 8 s |
| +26 s | 201 | 0.00 s | 3 s |
| +31 s | 201 | 0.00 s | 8 s |
| +36 s | 201 | 0.00 s | 3 s |
| +41 s | 201 | 0.01 s | 8 s |
| +46 s | 201 | 0.00 s | 3 s |
| +51 s | 201 | 0.00 s | 8 s |
| +56 s | 201 | 0.01 s | 3 s |
| +61 s | 201 | 0.01 s | 8 s |
| +66 s | 201 | 0.00 s | 3 s |
| +71 s | 201 | 0.01 s | 8 s |
| +76 s | 201 | 0.00 s | 3 s |
| +81 s | 201 | 0.00 s | 8 s |
| +86 s | 201 | 0.01 s | 3 s |
| +91 s | 201 | 0.01 s | 8 s |
| +96 s | 201 | 0.00 s | 3 s |
| +101 s | 201 | 0.01 s | 8 s |
| +106 s | 201 | 0.00 s | 3 s |
| +111 s | 201 | 0.00 s | 8 s |
| +116 s | 201 | 0.00 s | 2 s |
| +121 s | 201 | 0.01 s | 7 s |
| +126 s | 201 | 0.01 s | 2 s |
| +132 s | 201 | 0.01 s | 7 s |
| +137 s | 201 | 0.01 s | 2 s |
| +142 s | 201 | 0.00 s | 7 s |
| +147 s | 201 | 0.01 s | 2 s |
| +152 s | 201 | 0.00 s | 7 s |
| +157 s | 201 | 0.00 s | 2 s |
| +162 s | 201 | 0.00 s | 7 s |
| +167 s | 201 | 0.01 s | 2 s |
| +172 s | 201 | 0.01 s | 7 s |
| +177 s | 201 | 0.02 s | 2 s |
| +182 s | 201 | 0.00 s | 7 s |
| +187 s | 201 | 0.01 s | 2 s |
| +192 s | 201 | 0.01 s | 7 s |
| +197 s | 201 | 0.00 s | 2 s |
| +202 s | 201 | 0.01 s | 7 s |
| +207 s | 201 | 0.00 s | 2 s |
| +212 s | 201 | 0.01 s | 7 s |
| +217 s | 201 | 0.01 s | 2 s |
| +222 s | 201 | 0.01 s | 7 s |
| +227 s | 201 | 0.00 s | 2 s |
| +232 s | 201 | 0.00 s | 7 s |
| +237 s | 201 | 0.01 s | 2 s |

Pod and alert samples (every 5 s; only changes are listed):

| Sample | Target pods ready | Restarts | Firing alerts |
|---:|---|---:|---|
| -60 s | 3/3 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +2 s | 2/3 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +23 s | 3/3 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
