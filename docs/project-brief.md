# Project brief — GitOps CDC Data Platform on Kubernetes

## What this project is
A portfolio project for a DevOps engineer (3+ yrs, AWS/Terraform/EKS/CI-CD, data-platform background).
It shows a production-style platform built the way a platform team would build it:
Postgres change-data-capture → Debezium on Kafka → SeaweedFS (S3-compatible), deployed with
Terraform + Argo CD on a local Kubernetes cluster, with DevSecOps, observability/SLOs,
autoscaling, chaos testing and DR.

The audience is recruiters and interviewers. The repo must be clean, reproducible with one
command, and well documented.

## Hard constraints
- **Zero cost.** Use only free and open-source tools. No paid cloud resources, no trials, no
  tools that need a credit card or a paid licence. Never run `terraform apply` against AWS.
- **Runs on a laptop.** Target 12–16 GB RAM, with a documented "lite" profile for 8 GB:
  single Kafka broker in KRaft mode, monitoring stack optional.
- **Public GitHub repo.** GitHub Actions and GHCR are free for public repos.
- **Pin versions.** Look up current stable versions of each tool and chart when you add it,
  then pin them. Never use `latest` tags.
- **No secrets in git.** Use Kubernetes Secrets generated at bootstrap, or Sealed Secrets.
  Add a `.gitignore` and a gitleaks check in CI.
- **Never invent metrics.** Leave numbers in the README and docs as `TODO(measure)` until
  they are actually measured from a run.

## Stack
| Concern | Tool |
|---|---|
| Cluster | kind (3 nodes: 1 control plane, 2 workers) |
| IaC | Terraform (or OpenTofu) with kind/helm/kubernetes providers; state stored in SeaweedFS S3 backend after bootstrap (two stacks, see ADR 0003) |
| AWS IaC (validate-only) | `terraform/aws/` modules for VPC, EKS, IAM (IRSA), S3. CI runs `fmt`, `validate`, `tflint` and Checkov only, never `apply` |
| GitOps | Argo CD with app-of-apps pattern; Argo Rollouts for canary |
| Database | CloudNativePG (Postgres with logical replication enabled) |
| Streaming | Strimzi Kafka (KRaft) + Kafka Connect with Debezium Postgres connector |
| Object storage | SeaweedFS (replaces MinIO, which no longer ships pinned images — see ADR 0002); S3 sink connector writes to a bucket |
| App | Small Python service (`apps/orders-api`) writing to Postgres, plus a load generator |
| Autoscaling | KEDA scaling a consumer on Kafka consumer-group lag |
| Right-sizing | Goldilocks (VPA recommendations) |
| Observability | kube-prometheus-stack; Grafana dashboards as code (JSON in git); Alertmanager → Discord/Slack webhook (URL supplied via secret, optional) |
| SLO | Replication lag: e.g. 99% of changes land in object storage within 60s. Define as Prometheus recording rules plus burn-rate alerts |
| Supply chain | GitHub Actions: lint, test, Trivy (image + IaC), Checkov, gitleaks, SBOM (Syft), cosign keyless signing, push to GHCR |
| Policy | Kyverno: only signed images from GHCR; require resource limits; disallow `:latest` |
| Chaos | Chaos Mesh experiments (kill Kafka broker, kill Connect worker, network delay to Postgres) |
| DR | Velero backing up to SeaweedFS; scripted backup → delete namespace → restore, with measured RTO |

## Repo layout (target)
```
.
├── docs/project-brief.md
├── README.md                # architecture diagram (Mermaid), quickstart, demo GIF, results
├── Makefile                 # make up / down / demo / chaos / dr-test / lint
├── terraform/
│   ├── local/               # cluster/ (kind + SeaweedFS) and bootstrap/ (Argo CD) — applied
│   └── aws/                 # EKS-ready modules — validate-only
├── gitops/
│   ├── bootstrap/           # app-of-apps root
│   ├── platform/            # strimzi, cnpg, keda, kyverno, monitoring, velero, chaos-mesh
│   └── workloads/           # orders-api, kafka-connect, connectors, consumer
├── charts/                  # Helm charts written by hand for our own apps
├── apps/orders-api/         # Python service + load generator + Dockerfile + tests
├── images/kafka-connect/    # Kafka Connect image (Debezium + S3 sink plugins)
├── observability/           # dashboards/*.json, rules/*.yaml (SLOs, alerts)
├── chaos/                   # Chaos Mesh experiments
├── scripts/                 # bootstrap, dr-test.sh, measure-lag.sh
├── docs/
│   ├── architecture.md
│   ├── runbooks/            # one runbook per alert
│   ├── postmortems/         # written from real chaos runs
│   └── decisions/           # ADRs: why kind, why Strimzi, why KEDA, etc.
└── .github/workflows/       # ci-app.yml, ci-iac.yml, release.yml
```

## Build phases
Work one phase at a time. At the end of each phase:
1. Run it end to end and confirm it works.
2. Update the README and docs.
3. Make one focused commit (conventional commit message).
4. Stop and summarise what was done, how to verify it, and what is next. Wait for approval
   before starting the next phase.

**Phase 1 — Foundation:** repo skeleton, Makefile, kind cluster via Terraform, SeaweedFS, Argo CD
bootstrapped with app-of-apps. `make up` gives a healthy cluster with Argo CD synced.

**Phase 2 — Data path:** CloudNativePG Postgres, orders-api plus load generator, Strimzi Kafka,
Kafka Connect with Debezium source and S3 sink to SeaweedFS. Verify that an insert in Postgres
shows up as an object in the bucket.

**Phase 3 — CI/CD & supply chain:** GitHub Actions workflows (app and IaC), Trivy, Checkov,
gitleaks, SBOM, cosign keyless, GHCR. Hand-written Helm chart for orders-api. Argo Rollouts
canary. Kyverno policies enforcing signed images.

**Phase 4 — Observability & SLOs:** kube-prometheus-stack, Kafka/Connect/CNPG metrics,
dashboards as code, replication-lag SLO with recording rules and multi-window burn-rate
alerts, runbooks linked from alert annotations.

**Phase 5 — Scaling & efficiency:** KEDA on consumer lag (demo: spike load and watch it scale),
Goldilocks recommendations applied, and the 8 GB "lite" profile.

**Phase 6 — Reliability:** Chaos Mesh experiments, Velero DR script that measures RTO, and one
real postmortem written from an actual chaos run.

**Phase 7 — AWS-ready IaC & polish:** `terraform/aws` modules (VPC, EKS, IRSA, S3) passing
validate, tflint and Checkov in CI. Final README: Mermaid architecture diagram, quickstart,
results table with measured numbers, demo GIF instructions, and a "what I'd do in production
on AWS" section.

## Working rules
- Prefer simple and readable over clever. Comment the non-obvious parts, especially in
  Terraform and Helm.
- Every component gets resource requests and limits.
- Each script is idempotent and exits non-zero on failure (`set -euo pipefail`).
- If a tool won't run within the RAM budget, or a free option doesn't exist, stop and propose
  alternatives instead of substituting silently.
- Ask before deleting files, rewriting git history, or adding a new major tool not listed here.
- Keep the README honest: this runs on kind locally, and the AWS modules are validate-only.
