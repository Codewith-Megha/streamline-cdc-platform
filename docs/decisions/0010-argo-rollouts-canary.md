# 0010 — Canary releases with Argo Rollouts

- **Status:** Accepted
- **Date:** 2026-12-01

## Context
A new orders-api version should reach users gradually. If it can't serve
(for example, it can't reach Postgres), the release should stop on its own,
before it replaces every pod. There is no service mesh or ingress controller
on the laptop cluster.

## Decision
- Install **Argo Rollouts 1.10.2** (argo-helm OCI chart `2.43.12`) as a
  wave-1 platform app.
- orders-api ships as a hand-written Helm chart (`charts/orders-api`) whose
  workload is a `Rollout` with these canary steps:
  1. `setWeight: 50`. With 2 replicas, that is 1 canary pod next to 1 stable pod.
  2. **Analysis:** an `AnalysisTemplate` (`orders-api-smoke-test`, web
     provider) calls `/readyz` on the canary pods through the
     `orders-api-canary` Service, 3 times at 10 s intervals. A failure aborts
     the rollout and scales the canary down.
  3. `pause: 30s`, then full promotion.
- Without a traffic router, the split comes from the ratio of canary to
  stable pods behind the normal `orders-api` Service.
- Argo CD ignores the `rollouts-pod-template-hash` selector that Rollouts sets
  on the canary Service (`ignoreDifferences` + `RespectIgnoreDifferences`).

## Consequences
- **+** Checked in a run: a release from `sha-d1fc323` (0.1.0) to
  `sha-a3e4f02` (0.2.0).
  - Traffic was mixed between versions during the canary step.
  - The AnalysisRun succeeded.
  - Full promotion came about 87 s after Argo CD synced the change.
- **+** Rollouts happen entirely through GitOps: changing the image
  tag/digest in git is the release.
- **−** The weights are coarse (pod-count based). A traffic router (Gateway
  API, Istio or NGINX) would allow 5% / 25% steps.
- **−** The smoke test only checks readiness. Phase 4 adds Prometheus analysis
  of error rate and CDC lag as an extra gate.
- **−** The failure path (automatic abort) is configured but has not yet been
  exercised in a recorded run.
