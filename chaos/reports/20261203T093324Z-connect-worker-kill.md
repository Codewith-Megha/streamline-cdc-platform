# Chaos run: connect-worker-kill

- Run `chaos-20261203T093324Z`, 2026-12-03 09:33:25 UTC, commit `a0fef52`, profile `full`
- Fault: `PodChaos` on `streaming/strimzi.io/cluster=cdc,strimzi.io/kind=KafkaConnect` (chaos/connect-worker-kill.yaml), injected at T0, removed at T0+244 s; baseline started at T0-60 s
- Experiment: Kill the Kafka Connect worker that runs both connectors (Debezium source and S3 sink). Hypothesis: Strimzi recreates the pod, the connectors resume from their committed offsets, and no change is lost. Connect runs a single worker, so CDC stops until the new worker is up: the open question is for how long, and whether the freshness SLO and its alerts notice.

## Summary

| Measure | Value |
|---|---|
| Probe orders sent | 60 (60 accepted by the API, 0 failed) |
| Accepted probes lost (never reached S3) | 0 |
| Freshness before the fault (p50 / max) | 4.8 s / 9.8 s |
| Freshness after T0 (max) | 44.7 s |
| Probes over the 60 s SLO threshold | 0 of 48 sent after T0 |
| Back within the baseline band (max + 5 s) | +31 s after injection |
| Target pods | first not ready +2 s, all ready again +64 s; 0 container restart(s) |
| Alerts that started firing | none |
| Alerts already firing before T0 | InfoInhibitor, NodeClockNotSynchronising, PrometheusOperatorRejectedResources, Watchdog |
| orders-api: slowest probe request | 0.01 s |

## Timeline

Offsets are from T0 (fault injected). Freshness = probe order sent through the API until the S3 object holding its change event was written (1 s resolution).

| Sent | API | API time | Freshness |
|---:|---|---:|---:|
| -60 s | 201 | 0.00 s | 0 s |
| -55 s | 201 | 0.00 s | 5 s |
| -50 s | 201 | 0.01 s | 0 s |
| -45 s | 201 | 0.01 s | 5 s |
| -40 s | 201 | 0.01 s | 0 s |
| -35 s | 201 | 0.01 s | 5 s |
| -30 s | 201 | 0.01 s | 0 s |
| -25 s | 201 | 0.01 s | 5 s |
| -20 s | 201 | 0.01 s | 0 s |
| -15 s | 201 | 0.00 s | 5 s |
| -10 s | 201 | 0.01 s | 10 s |
| -5 s | 201 | 0.01 s | 5 s |
| +0 s | 201 | 0.01 s | 45 s |
| +6 s | 201 | 0.00 s | 40 s |
| +11 s | 201 | 0.01 s | 35 s |
| +16 s | 201 | 0.01 s | 30 s |
| +21 s | 201 | 0.01 s | 25 s |
| +26 s | 201 | 0.01 s | 20 s |
| +31 s | 201 | 0.00 s | 14 s |
| +36 s | 201 | 0.01 s | 9 s |
| +41 s | 201 | 0.01 s | 4 s |
| +46 s | 201 | 0.01 s | 8 s |
| +51 s | 201 | 0.01 s | 3 s |
| +56 s | 201 | 0.00 s | 8 s |
| +61 s | 201 | 0.01 s | 3 s |
| +66 s | 201 | 0.00 s | 8 s |
| +71 s | 201 | 0.01 s | 3 s |
| +76 s | 201 | 0.01 s | 8 s |
| +81 s | 201 | 0.01 s | 3 s |
| +86 s | 201 | 0.00 s | 8 s |
| +91 s | 201 | 0.00 s | 3 s |
| +96 s | 201 | 0.01 s | 8 s |
| +101 s | 201 | 0.00 s | 3 s |
| +106 s | 201 | 0.00 s | 8 s |
| +111 s | 201 | 0.00 s | 3 s |
| +116 s | 201 | 0.01 s | 8 s |
| +121 s | 201 | 0.00 s | 3 s |
| +126 s | 201 | 0.00 s | 8 s |
| +132 s | 201 | 0.01 s | 3 s |
| +137 s | 201 | 0.00 s | 8 s |
| +142 s | 201 | 0.00 s | 3 s |
| +147 s | 201 | 0.00 s | 8 s |
| +152 s | 201 | 0.01 s | 3 s |
| +157 s | 201 | 0.01 s | 7 s |
| +162 s | 201 | 0.00 s | 2 s |
| +167 s | 201 | 0.01 s | 7 s |
| +172 s | 201 | 0.00 s | 2 s |
| +177 s | 201 | 0.01 s | 7 s |
| +182 s | 201 | 0.01 s | 2 s |
| +187 s | 201 | 0.01 s | 7 s |
| +192 s | 201 | 0.00 s | 2 s |
| +197 s | 201 | 0.01 s | 7 s |
| +202 s | 201 | 0.01 s | 2 s |
| +207 s | 201 | 0.00 s | 7 s |
| +212 s | 201 | 0.00 s | 2 s |
| +217 s | 201 | 0.01 s | 7 s |
| +222 s | 201 | 0.01 s | 2 s |
| +227 s | 201 | 0.00 s | 7 s |
| +232 s | 201 | 0.00 s | 2 s |
| +237 s | 201 | 0.00 s | 7 s |

Pod and alert samples (every 5 s; only changes are listed):

| Sample | Target pods ready | Restarts | Firing alerts |
|---:|---|---:|---|
| -60 s | 1/1 | 0 | InfoInhibitor,NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +2 s | 0/1 | 0 | InfoInhibitor,NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +23 s | 0/1 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +64 s | 1/1 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +84 s | 1/1 | 0 | InfoInhibitor,NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
| +172 s | 1/1 | 0 | NodeClockNotSynchronising,PrometheusOperatorRejectedResources,Watchdog |
