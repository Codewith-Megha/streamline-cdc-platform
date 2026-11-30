# Streamline CDC Platform

A production-style **change-data-capture platform on Kubernetes**, built the way a
platform team would build it: Postgres → Debezium on Kafka → S3-compatible object
storage. It is deployed with **Terraform + Argo CD (GitOps)** on a local
[kind](https://kind.sigs.k8s.io/) cluster and runs entirely on a laptop at zero cost.

> **Honest scope:** everything runs locally on kind. The AWS modules (Phase 7)
> are validate-only: CI runs `fmt`, `validate`, `tflint` and Checkov against
> them, and nothing is ever applied to AWS.

## Status

| Phase | Scope | Status |
|---|---|---|
| 1. Foundation | Repo skeleton, Makefile, kind via Terraform, S3 store, Argo CD app-of-apps | ✅ done |
| 2. Data path | CloudNativePG, orders-api + load generator, Strimzi Kafka, Debezium, S3 sink | ⏳ next |
| 3. CI/CD & supply chain | GitHub Actions, Trivy, Checkov, gitleaks, SBOM, cosign, Kyverno, Argo Rollouts | planned |
| 4. Observability & SLOs | kube-prometheus-stack, dashboards as code, replication-lag SLO, burn-rate alerts | planned |
| 5. Scaling & efficiency | KEDA on consumer lag, Goldilocks, 8 GB lite profile | planned |
| 6. Reliability | Chaos Mesh, Velero DR with measured RTO, postmortem | planned |
| 7. AWS-ready IaC | VPC / EKS / IRSA / S3 modules, final polish | planned |

## Architecture (Phase 1)

```mermaid
flowchart LR
  dev["make up"] --> tf1["Terraform<br/>cluster stack"]
  tf1 --> kind["kind cluster<br/>1 control plane + 2 workers"]
  tf1 --> s3[("SeaweedFS<br/>S3 API")]
  dev --> tf2["Terraform<br/>bootstrap stack"]
  tf2 -- "remote state + lock" --> s3
  tf2 --> argo["Argo CD"]
  argo -- "app-of-apps" --> apps["platform / workloads<br/>Applications"]
  git[("this repo<br/>gitops/")] --> argo
```

More detail, including the target data path, is in
[docs/architecture.md](docs/architecture.md). Design decisions are recorded in
[docs/decisions](docs/decisions/README.md).

> **Why SeaweedFS and not MinIO?** MinIO no longer publishes pinned community
> images (Docker Hub repos removed; quay.io has `latest` only) and is in
> maintenance mode. See [ADR 0002](docs/decisions/0002-seaweedfs-instead-of-minio.md).

## Quickstart

### Prerequisites

| Tool | Version tested | Install |
|---|---|---|
| Docker (Desktop or Engine) | 29.x | https://docs.docker.com/get-docker/ |
| kind | 0.33.0 | https://kind.sigs.k8s.io/docs/user/quick-start/#installation |
| kubectl | 1.37 | https://kubernetes.io/docs/tasks/tools/ |
| Terraform (or OpenTofu) | 1.17.2 (>= 1.9) | https://developer.hashicorp.com/terraform/install |
| make, git, curl | any recent | your OS package manager |
| helm, shellcheck *(optional, for `make lint`)* | 3.22 / 0.9 | https://helm.sh/docs/intro/install/ |

Give Docker **at least 8 GB of RAM**. Phase 1 alone uses about 1.9 GiB (see
[Results](#results)); later phases add Kafka, Postgres and monitoring.

```bash
make prereqs   # checks tool versions, that Docker is running, and free RAM
```

### Bring it up

Argo CD syncs from the **remote** git repo, at the branch you have checked out.
Push your branch before running `make up`.

```bash
make up
```

`make up` is idempotent: run it again to converge. When it finishes, the output shows:

| What | Where |
|---|---|
| Argo CD UI | http://127.0.0.1:8080, user `admin`, password from `make argocd-password` |
| S3 API (SeaweedFS) | http://127.0.0.1:8333, credentials from `make s3-credentials` |
| kubectl context | `kind-streamline` |

### Verify

```bash
make status
```

```bash
kubectl --context kind-streamline -n argocd get applications
```

Expected: `root`, `platform` and `workloads` all show `Synced` and `Healthy`. `make up` already
blocks until that is true and fails after 10 minutes.

Check that the Terraform state really is in the in-cluster bucket:

```bash
eval "$(make -s s3-credentials)"
curl -s --aws-sigv4 "aws:amz:us-east-1:s3" --user "$AWS_ACCESS_KEY_ID:$AWS_SECRET_ACCESS_KEY" \
  "$AWS_ENDPOINT_URL/terraform-state?list-type=2"
```

### Tear down

```bash
make down
```

### All targets

```text
make help
```

| Target | What it does |
|---|---|
| `prereqs` | Check tools, Docker and memory |
| `up` | Cluster + S3 store + Argo CD, then wait until all apps are Synced/Healthy |
| `down` | Delete the cluster and everything in it |
| `status` | Nodes, Argo CD apps, unhealthy pods, S3 health |
| `argocd-password` | Print the Argo CD admin password |
| `s3-credentials` | Print `export` lines for the S3 credentials |
| `lint` | `terraform fmt`/`validate`, `helm lint`, `kustomize build`, `shellcheck` |

## Repository layout

```text
.
├── Makefile                    # entry points (make help)
├── terraform/
│   └── local/
│       ├── cluster/            # stack 1: kind + SeaweedFS (local state)
│       └── bootstrap/          # stack 2: Argo CD + root app (state in S3)
├── gitops/
│   ├── bootstrap/              # app-of-apps Helm chart -> child Applications
│   ├── platform/               # platform components (namespaces now; operators later)
│   └── workloads/              # our apps (namespace now; orders-api etc. later)
├── scripts/                    # bootstrap / teardown / wait / prereq checks
└── docs/
    ├── architecture.md
    ├── decisions/              # ADRs
    ├── runbooks/               # one per alert (Phase 4)
    └── postmortems/            # from real chaos runs (Phase 6)
```

## Design principles

- **Zero cost, laptop-first.** Free and open-source tools only; nothing needs a credit card.
- **Pinned versions everywhere.** No `latest` tags: charts, images, providers and
  the kind node image (by digest) are all pinned.
- **No secrets in git.** The S3 key and Argo CD admin password are generated at
  bootstrap and live only in Kubernetes Secrets and git-ignored local state.
- **Every container has requests and limits.** LimitRanges in each app namespace
  are a safety net; Kyverno will enforce it in Phase 3.
- **Idempotent scripts** with `set -euo pipefail`.

## Troubleshooting

**Port 8080 or 8333 already in use.** Override the host ports:

```bash
export TF_VAR_argocd_host_port=18080 TF_VAR_s3_host_port=18333
```

`make up` points the bootstrap stack's S3 backend at whichever port you choose.

**kubelet fails with "kubelet is configured to not run on a host using cgroup v1".**
Kubernetes 1.35+ refuses cgroup v1 by default. `make prereqs` warns when it sees a
cgroup v1 host. Upgrading the host to cgroup v2 is the real fix. To opt in
anyway, create a git-ignored `terraform/local/cluster/host.auto.tfvars`:

```hcl
extra_kubeadm_config_patches = ["kind: KubeletConfiguration\nfailCgroupV1: false\n"]
```

**Pods fail with `failed to update /proc/self/oom_score_adj: Permission denied`**
(for example with rootless Docker). Add this to the same file:

```hcl
extra_containerd_config_patches = ["[plugins.\"io.containerd.grpc.v1.cri\"]\n  restrict_oom_score_adj = true\n"]
```

**Argo CD apps stuck in `Unknown` / `ComparisonError`.** Argo CD can't fetch the
revision. Check that your branch is pushed, or set `GITOPS_REVISION=main make up`.

**Behind a corporate proxy.** Pass extra Argo CD Helm values through the
`argocd_extra_values` variable of `terraform/local/bootstrap`, for example
`repoServer.env` with `HTTPS_PROXY`.

## Results

Numbers are filled in only from real runs.

| Metric | Value | Measured on |
|---|---|---|
| `make up` from scratch → all apps Synced/Healthy | 101 s (images pre-cached) | Linux VM, 4 vCPU / 16 GB, 2026-11-30 |
| `make up` re-run (no changes) | 7 s, 0 resources changed | same |
| `make down` | 15 s | same |
| Memory of the 3 kind nodes after Phase 1 | ~1.9 GiB (`docker stats`) | same |
| Argo CD self-heal of a deleted object | ~2 s | same |
| `make up` from scratch on a laptop (cold image pulls) | TODO(measure) | |
| CDC end-to-end lag p99 | TODO(measure) (Phase 4) | |
| DR restore RTO | TODO(measure) (Phase 6) | |
