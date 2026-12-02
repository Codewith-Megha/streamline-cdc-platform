# 0013 — Right-sizing with VPA/Goldilocks, and an 8 GB lite profile

- **Status:** Accepted
- **Date:** 2026-12-02

## Context
Every container has requests and limits, which Kyverno enforces. Until now
they were educated guesses. The full platform needs about 9.5 GiB of node
memory, which doesn't fit an 8 GB laptop. The brief asks for Goldilocks
recommendations to be applied, and for a documented 8 GB profile with a single
Kafka broker and optional monitoring.

## Decision

**Right-sizing, recommendation-only:**
- **metrics-server** (with `--kubelet-insecure-tls`, needed for kind's
  self-signed kubelet certificates) provides the resource metrics API.
- The **VPA recommender** (chart 0.17.0, VPA 1.8.1) runs *without* the updater
  or admission controller, so nothing is resized behind GitOps' back.
- **Goldilocks** creates `updateMode: Off` VPAs for Deployments in namespaces
  labelled `goldilocks.fairwinds.com/enabled=true` (`orders`, `streaming`,
  `storage`) and shows them in a dashboard (`make goldilocks`).
- The Rollout and the operator-managed workloads (Kafka node pool, Kafka
  Connect, CloudNativePG) get explicit VPAs (`gitops/platform/rightsizing`),
  because Goldilocks only handles built-in controllers.
- Recommendations are **applied as reviewed git changes** to requests and
  limits. `make rightsizing` prints them next to the current values.
  - Requests are set near the VPA target.
  - Limits keep headroom above the upper bound.

**Profiles:**
- `PROFILE=lite make up` passes `profile=lite` from Terraform to the root app
  to the app-of-apps chart.
- In `gitops/bootstrap/values.yaml`, an app can be limited to some profiles
  (`profiles: [full]`) and carry `lite:` overrides that are deep-merged.
- **Lite drops:** monitoring, observability, the SLO prober, VPA, Goldilocks and
  the right-sizing VPAs.
- **Lite changes:**
  - Kafka runs **one node at replication factor 1** (kustomize overlay
    `gitops/platform/kafka/lite`), with a smaller heap.
  - Kafka Connect's internal topics use RF 1.
  - orders-api runs 1 replica, with its PodMonitor and Prometheus canary
    analysis switched off (the readiness smoke test stays).
- **Lite changes the cluster:** kind runs **1 control plane + 1 worker**
  instead of 2 workers. Each node costs about 0.6 GiB of overhead (kubelet,
  containerd, the node container). The full profile keeps the 3 nodes from
  the brief. `make up` refuses to change the node count of an existing
  cluster.
- **Lite keeps:** Kyverno (without its reports controller), Argo Rollouts,
  KEDA and metrics-server. The security and delivery story stays the same.

## Applied recommendations (2026-12-02)
Measured on the full profile (Linux VM, 4 vCPU / 16 GB) after about 45
minutes of normal load (~2 orders/s) and three `make scale-demo` bursts
(40 orders/s for 180 s each). Shown is the VPA *target* per container. The
upper bounds were still very wide with this little data, so they were not
used.

Rules:
- **Requests** move to the target, rounded up with a little headroom.
- **Memory limits** stay at or above about 1.25× the target, and are raised
  where usage was close to the limit.
- **CPU limits** are unchanged, so bursting is still allowed.
- **JVM heaps** are unchanged.

| Workload / container | Before: request → limit | VPA target | After: request → limit | Finding |
|---|---|---|---|---|
| Kafka Connect `cdc-connect` | 250m/768Mi → 1/1Gi | 93m / 990Mi | 100m/1Gi → 1/**1280Mi** | **ran at ~97% of its memory limit** |
| Strimzi cluster operator | 100m/256Mi → 1/384Mi | 23m / 334Mi | 25m/384Mi → 1/**512Mi** | near its limit |
| Entity operator `topic-operator` | 50m/192Mi → 500m/256Mi | 23m / 214Mi | 25m/256Mi → 500m/**320Mi** | near its limit |
| Entity operator `user-operator` | 50m/192Mi → 500m/256Mi | 11m / 194Mi | **removed** | idle: there are no KafkaUser resources |
| SeaweedFS | 50m/128Mi → 500m/512Mi | 23m / 214Mi | 25m/**256Mi** → 500m/512Mi | request below real use |
| Kafka node (each of 3) | 200m/768Mi → 1/1Gi | 126m / 776Mi | 125m/800Mi → 1/1Gi | |
| Postgres `orders-db` | 100m/256Mi → 1/512Mi | 78m / 137Mi | 80m/192Mi → 1/512Mi | over-requested |
| orders-api (per pod) | 50m/96Mi → 500m/192Mi | 126m / 104Mi | **125m**/112Mi → 500m/192Mi | CPU under-requested |
| orders-consumer (per pod) | 50m/64Mi → 500m/128Mi | 11m / 34Mi | 15m/48Mi → 500m/128Mi | over-requested |
| orders-loadgen | 20m/48Mi → 200m/96Mi | 11m / 22Mi | 10m/32Mi → 200m/96Mi | over-requested |
| cdc-prober | 20m/48Mi → 200m/128Mi | 11m / 47Mi | 10m/64Mi → 200m/128Mi | memory request too tight |

The most valuable finding was not saving memory. It was that **Kafka Connect
and two Strimzi operators were running close to their memory limits**, the
kind of headroom problem that later shows up as an OOMKill under load.
CPU requests for the small Python services were mostly too high; orders-api's
was too low.

## Lite profile: measured
- `PROFILE=lite make up` from scratch: 12 apps Synced/Healthy in 337 s, on 2 kind nodes.
- `docker stats` shows about 6.3 GiB, but that includes reclaimable page cache.
  The pods' working set is 4.4 GiB.
- With the two node containers **capped at 6 GiB** (2.5 + 3.5 GiB) for about 11
  minutes, the lite profile passed three `make demo` runs and two
  `make scale-demo` bursts (KEDA 1 → 3 → 1). Usage settled around 5.1–5.2
  GiB, with no OOM kills, evictions or restarts.
- That supports **`memory=6GB` for WSL on an 8 GB laptop**. It is not yet
  verified on real 8 GB hardware: TODO(measure).

## Consequences
- **+** The same repo and the same command serve both laptop sizes. The
  difference is a reviewed values file, not a fork.
- **+** Resources are based on measured usage, not guesses, and the advice
  stays visible.
- **−** Lite has **no durability margin**: one broker, RF 1. That's fine for a
  laptop demo and unacceptable in production.
- **−** Kafka can't change a topic's replication factor in place, so
  switching profiles means `make down` first.
- **−** VPA recommendations from a few hours on a laptop reflect laptop load.
  Production would size from weeks of real traffic and keep VPA in
  recommendation mode for stateful workloads.
