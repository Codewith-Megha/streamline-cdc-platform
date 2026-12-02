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
- **Lite keeps:** Kyverno, Argo Rollouts, KEDA and metrics-server. The security
  and delivery story stays the same.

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
