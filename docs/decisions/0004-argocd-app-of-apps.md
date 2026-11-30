# 0004 — Argo CD app-of-apps, rendered as a Helm chart

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
After bootstrap, everything in the cluster should come from git through Argo CD.
Terraform should create as little as possible inside the cluster.
Feature branches should be testable end to end without editing manifests.

Options: one Application per component created by Terraform, ApplicationSets,
or the app-of-apps pattern.

## Decision
- Terraform installs Argo CD (argo-helm chart `10.20.0`, Argo CD `v3.6.3`) and
  exactly **one** `Application`: `root`, from a tiny local chart
  (`terraform/local/bootstrap/charts/root-app`).
- `root` points at `gitops/bootstrap`, a Helm chart that renders one child
  `Application` per entry in its `values.yaml`. An entry is either a directory
  in this repo or an upstream Helm chart (the operators, from OCI registries).
- Sync waves order the children: namespaces → operators → data services
  (Postgres, Kafka) → workloads. A custom Application health check (in the
  Argo CD values) makes each wave wait until the previous one is Healthy.
  Without it, Argo CD would not wait for child apps.
- `repoURL` and `revision` flow from Terraform → `root` → every child, so
  `make up` on a feature branch makes the whole platform track that branch.
- All apps use automated sync with `prune` and `selfHeal`.

## Consequences
- **+** Adding a component is a git change: add a directory (or a chart
  reference) and an entry in `gitops/bootstrap/values.yaml`. No Terraform
  change is needed.
- **+** Drift is corrected automatically (`selfHeal`).
- **+** The root app is created in a separate Helm release after Argo CD, so the
  Application CRD is already registered when the first Application is created.
- **−** Argo CD syncs from the **remote** repo, so local commits must be pushed
  before the cluster sees them. `bootstrap.sh` warns when they are not.
- ApplicationSets would also work. App-of-apps was chosen because it is the
  simpler, more widely recognised pattern for a fixed set of components.
