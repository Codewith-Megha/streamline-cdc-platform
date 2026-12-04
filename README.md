# Streamline CDC Platform

[![ci-app](https://github.com/codewith-megha/streamline-cdc-platform/actions/workflows/ci-app.yml/badge.svg)](https://github.com/codewith-megha/streamline-cdc-platform/actions/workflows/ci-app.yml)
[![ci-iac](https://github.com/codewith-megha/streamline-cdc-platform/actions/workflows/ci-iac.yml/badge.svg)](https://github.com/codewith-megha/streamline-cdc-platform/actions/workflows/ci-iac.yml)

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
| 2. Data path | CloudNativePG, orders-api + load generator, Strimzi Kafka, Debezium, S3 sink | ✅ done |
| 3. CI/CD & supply chain | GitHub Actions, Trivy, Checkov, gitleaks, SBOM, cosign, Kyverno, Argo Rollouts | ✅ done |
| 4. Observability & SLOs | kube-prometheus-stack, dashboards as code, replication-lag SLO, burn-rate alerts | ✅ done |
| 5. Scaling & efficiency | KEDA on consumer lag, Goldilocks, 8 GB lite profile | ✅ done |
| 6. Reliability | Chaos Mesh, Velero DR with measured RTO, postmortem | ✅ done |
| 7. AWS-ready IaC | VPC / EKS / IRSA / S3 modules (validate-only), final polish | ✅ done |

## Architecture

```mermaid
flowchart LR
  lg["load generator"] --> api["orders-api<br/>(FastAPI)"]
  api --> pg[("Postgres 18<br/>CloudNativePG")]
  pg -- "WAL (logical decoding)" --> dbz["Debezium source<br/>Kafka Connect"]
  dbz --> k[("Kafka 4.3 KRaft<br/>Strimzi, 3 nodes")]
  k --> sink["S3 sink<br/>Kafka Connect"]
  sink --> s3[("SeaweedFS<br/>s3://cdc-events")]
  k --> cons["orders-consumer<br/>1–3 replicas"]
  keda{"KEDA<br/>consumer-group lag"} -. "scales" .-> cons

  subgraph delivery["Supply chain and delivery"]
    direction LR
    ci["GitHub Actions<br/>test · Trivy · SBOM · cosign"] --> ghcr[("GHCR<br/>signed images")]
    ghcr --> kyv{"Kyverno<br/>signature, limits, no :latest"}
    git[("git: gitops/<br/>tag@digest")] --> argo["Argo CD<br/>app-of-apps"]
    argo --> kyv --> ro["Argo Rollouts<br/>canary + smoke test + error rate"]
  end

  subgraph obs["Observability"]
    direction LR
    probe["cdc-prober<br/>insert → visible in S3"] --> prom[("Prometheus<br/>SLO recording rules")]
    prom --> am["Alertmanager<br/>burn-rate pages → runbooks"]
    prom --> graf["Grafana<br/>dashboards as code"]
  end
  probe -. "probe orders" .-> api
  probe -. "reads" .-> s3
```

Every row change in `orders` becomes a JSON line (the full Debezium `before`/`after`
envelope) in `s3://cdc-events/cdc.public.orders/dt=YYYY-MM-DD/hr=HH/…jsonl.gz`.
More detail is in [docs/architecture.md](docs/architecture.md); decisions are in
[docs/decisions](docs/decisions/README.md).

| Component | Version | Why it was chosen |
|---|---|---|
| kind / Kubernetes | 0.33.0 / 1.37.0 | [ADR 0001](docs/decisions/0001-kind-for-local-kubernetes.md) |
| SeaweedFS (S3) | 4.55 | [ADR 0002](docs/decisions/0002-seaweedfs-instead-of-minio.md): MinIO no longer ships pinned images |
| Argo CD | 3.6.3 (chart 10.20.0) | [ADR 0004](docs/decisions/0004-argocd-app-of-apps.md) |
| Strimzi / Kafka | 1.3.1 / 4.3.2 | [ADR 0005](docs/decisions/0005-strimzi-kafka-kraft.md) |
| CloudNativePG / Postgres | 1.30.2 / 18.7 | [ADR 0006](docs/decisions/0006-cloudnativepg.md) |
| Debezium / Aiven S3 sink | 3.7.1.Final / 3.4.3 | [ADR 0007](docs/decisions/0007-kafka-connect-image-and-connectors.md) |
| Kyverno | 1.20.0 (chart 3.10.0) | [ADR 0009](docs/decisions/0009-supply-chain.md) |
| Argo Rollouts | 1.10.2 (chart 2.43.12) | [ADR 0010](docs/decisions/0010-argo-rollouts-canary.md) |
| kube-prometheus-stack (Prometheus / Grafana) | 94.3.0 (3.16.0 / 13.3.2) | [ADR 0011](docs/decisions/0011-observability-and-slo.md) |
| KEDA | 2.21.1 | [ADR 0012](docs/decisions/0012-keda-lag-autoscaling.md) |
| metrics-server / VPA (recommender) / Goldilocks | 0.9.0 / 1.8.1 / 4.16 | [ADR 0013](docs/decisions/0013-rightsizing-and-lite-profile.md) |
| Chaos Mesh / cert-manager | 2.8.9 / 1.21.3 | [ADR 0014](docs/decisions/0014-chaos-mesh-and-cert-manager.md) |
| Velero / AWS plugin (Kopia file-system backup) | 1.18.5 (chart 12.2.5) / 1.14.5 | [ADR 0015](docs/decisions/0015-velero-dr-drill.md) |
| AWS provider / tflint / tflint-ruleset-aws (validate-only, `terraform/aws`) | 6.74.0 / 0.66.0 / 0.50.0 | [ADR 0016](docs/decisions/0016-aws-ready-iac.md) |
| Trivy / Checkov / gitleaks / Syft / cosign | 0.76.2 / 3.4.12 / 8.30.1 / via sbom-action 0.24.4 / 3.1.6 | [ADR 0009](docs/decisions/0009-supply-chain.md) |

## Quickstart

### Prerequisites

| Tool | Version tested | Install |
|---|---|---|
| Docker (Desktop or Engine) | 29.x | https://docs.docker.com/get-docker/ |
| kind | 0.33.0 | https://kind.sigs.k8s.io/docs/user/quick-start/#installation |
| kubectl | 1.37 | https://kubernetes.io/docs/tasks/tools/ |
| Terraform (or OpenTofu) | 1.17.2 (>= 1.9) | https://developer.hashicorp.com/terraform/install |
| make, git, curl, jq, python3, bash ≥ 4.4 | any recent | your OS package manager (macOS: `brew install bash jq`) |
| helm, shellcheck, tflint *(optional, for `make lint`)* | 3.22 / 0.9 / 0.66 | https://helm.sh/docs/intro/install/ |

**Memory:** the full profile uses about **9.3 GiB** and needs a **16 GB
laptop** with **12 GB** given to Docker/WSL. On an **8 GB laptop**, use the
**lite profile** (`PROFILE=lite make up`): one Kafka broker, two kind nodes,
and no monitoring or right-sizing tools. It ran within a **6 GiB** memory cap
in testing. See [Results](#results) and
[Lite profile](#lite-profile-8-gb-laptops).

**Windows:** run everything inside **WSL2 (Ubuntu)** with Docker Desktop's WSL
integration turned on. Clone the repo into the Linux home folder (`~`), not
`/mnt/c`. Set the memory limit in `%USERPROFILE%\.wslconfig`:

```ini
[wsl2]
# 16 GB laptop, full profile. On an 8 GB laptop use memory=6GB and PROFILE=lite.
memory=12GB
# 6+ CPUs recommended for the full profile. Leave processors= out (WSL then
# uses all of them) or set it to about half your logical CPUs.
processors=8
```

Then run `wsl --shutdown` (in PowerShell) and restart Docker Desktop.

The full profile ran fine on a 4-vCPU / 16 GB Linux VM. On a 16 GB Windows
laptop with `processors=4` and `memory=12GB`, it did not stay stable: WSL was
swapping, the API server fell behind, and controllers kept restarting (the
scheduler, controller-manager and operators each 20–37 times in 43 h, far more
than the few WSL and Docker restarts in that time explain). That led
to startup timeouts in Kafka Connect, Argo CD and Grafana. `make prereqs` warns
when Docker has fewer than 6 CPUs for the full profile.

```bash
make prereqs   # checks tool versions, that Docker is running, and free RAM
```

### Bring it up

Argo CD syncs from the **remote** git repo, at the branch you have checked out.
Push your branch before running `make up`.

```bash
make up
```

`make up` creates everything and blocks until all Argo CD apps (21 in the full
profile) are Synced and Healthy. Our two images are not built locally: the cluster pulls the
versions that CI built, scanned and signed, pinned by digest in `gitops/`, and
Kyverno checks their signatures before they run. The first run downloads about
2.5 GB of images. It is idempotent: run it again to converge.

| What | Where |
|---|---|
| Argo CD UI | http://127.0.0.1:8080, user `admin`, password from `make argocd-password` |
| orders-api (OpenAPI docs) | http://127.0.0.1:8081/docs |
| Grafana | http://127.0.0.1:3000, user `admin`, password from `make grafana-password`; dashboards in folder *Streamline* |
| S3 API (SeaweedFS) | http://127.0.0.1:8333, credentials from `make s3-credentials` |
| kubectl context | `kind-streamline` |

### See CDC working

```bash
make demo
```

The demo creates an order through the API, waits until the matching change
event appears as an object in the S3 bucket, then prints the event and the
end-to-end latency.

Try it yourself:

```bash
curl -s -X POST http://127.0.0.1:8081/orders -H 'Content-Type: application/json' \
  -d '{"customer_id": "me", "amount_cents": 1999}'
```

```bash
kubectl --context kind-streamline -n streaming get kafkaconnectors
```

The load generator adds about 2 orders per second in the background. To pause it:

```bash
kubectl --context kind-streamline -n orders scale deploy/orders-loadgen --replicas=0
```

### Watch the freshness SLO

The SLO is **99% of database changes visible in S3 within 60 s**. A prober
inserts an order every 15 s and times how long it takes to appear in the bucket.

```bash
make slo
```

This prints the SLI, the p50/p95/p99 latency and the error budget left
(`WINDOW=1h` by default). The Grafana dashboard **CDC pipeline & freshness SLO**
shows the burn rate and each hop of the pipeline.

![CDC freshness SLO dashboard during a real object-store outage](docs/images/grafana-cdc-freshness-slo.png)

*A real run on a cluster about an hour old. SeaweedFS was stopped at 11:47 and
restored at 11:54. Probes time out, the 5m burn rate hits 100×, and both
`CDCFreshnessErrorBudgetBurn` (page) and `KafkaConnectConnectorFailed` fire.
The red SLI and budget tiles are what an outage like that does to a young
cluster's budget.*

Alerts follow the multi-window burn-rate pattern (page at 14.4× over 1h & 5m).
Every alert links to a runbook in [docs/runbooks](docs/runbooks/README.md). To
get them in chat, create a Discord or Slack incoming webhook and run one of the
following. You'll be prompted for the URL, which is stored as a Kubernetes
Secret, never in git.

```bash
make alerts-discord
```

```bash
make alerts-slack
```

### Ship a change: CI → signed image → canary

1. Push a change under `apps/orders-api/`. **ci-app** runs the tests, builds the
   image, fails on fixable HIGH/CRITICAL vulnerabilities, generates an SPDX
   SBOM, pushes `ghcr.io/codewith-megha/streamline-orders-api:sha-<commit>`, and
   signs it (cosign keyless). The job summary shows the digest.
2. Put that tag and digest under `orders-api` → `values.image` in
   `gitops/bootstrap/values.yaml` and push. Argo CD syncs, Kyverno verifies the
   signature, and Argo Rollouts runs the canary: 50% → analysis (readiness smoke
   test + the canary's 5xx ratio from Prometheus) → 30 s pause → 100%.

Watch the canary:

```bash
kubectl --context kind-streamline -n orders get rollout orders-api -w
```

```bash
curl -s http://127.0.0.1:8081/healthz
```

The `version` in `/healthz` shows which version answered.

Verify a signature yourself:

```bash
cosign verify ghcr.io/codewith-megha/streamline-orders-api:sha-a3e4f02 \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github.com/[Cc]odewith-[Mm]egha/streamline-cdc-platform/'
```

Optional: push a tag `vX.Y.Z`, and **release** verifies the signature for that
commit and re-tags the same digest as `X.Y.Z` (build once, promote).

### Watch it autoscale (KEDA)

```bash
make scale-demo
```

The demo adds a burst of 40 orders/s for 3 minutes on top of the normal load.
It prints the consumer group's lag and the number of `orders-consumer` replicas
while KEDA scales out (up to 3, one per partition), the backlog drains, and the
consumer scales back to 1. See [ADR 0012](docs/decisions/0012-keda-lag-autoscaling.md).

### Right-size it (VPA + Goldilocks)

```bash
make rightsizing
```

This prints VPA recommendations next to each container's current requests.

```bash
make goldilocks
```

This opens the Goldilocks dashboard on http://127.0.0.1:8085. VPA only
*recommends*; the recommendations were applied to the manifests as a reviewed
change. See [ADR 0013](docs/decisions/0013-rightsizing-and-lite-profile.md).

### Break it on purpose (chaos + DR)

Full profile only. Each run writes a report with measured numbers.

```bash
make chaos EXPERIMENT=connect-worker-kill
```

Experiments are in [`chaos/`](chaos/): `kafka-broker-kill`,
`connect-worker-kill` and `postgres-network-delay`. The runner sends a probe
order every 5 s through orders-api, injects the fault, and measures when each
probe lands in S3. It also records pod readiness and firing alerts, then writes
`chaos/reports/<time>-<experiment>.md`. See
[ADR 0014](docs/decisions/0014-chaos-mesh-and-cert-manager.md).
`postgres-network-delay` uses `tc netem`, so the Docker host's kernel needs the
`sch_netem` module.

```bash
make dr-test
```

The DR drill backs up the `orders` namespace with Velero and **deletes it**
while the load generator writes. It then restores it and measures RTO and RPO.
It checks that every order is back, that ids are not reused, and that CDC
still reaches S3. It pauses Argo CD auto-sync for those apps while it runs, and
writes `docs/dr/<time>-dr-test.md`. See
[ADR 0015](docs/decisions/0015-velero-dr-drill.md) and the
[postmortem](docs/postmortems/2026-12-03-cdc-skipped-changes-after-restore.md)
from the drill that found CDC silently broken after a restore.

### Lite profile (8 GB laptops)

```bash
make down
```

```bash
PROFILE=lite make up
```

| | full | lite |
|---|---|---|
| kind nodes | 1 control plane + 2 workers | 1 control plane + 1 worker |
| Kafka | 3 KRaft nodes, RF 3, `min.insync.replicas` 2 | 1 node, RF 1 (no failover) |
| Monitoring, SLO prober, dashboards, alerts | yes | no |
| VPA / Goldilocks | yes | no |
| Kyverno (admission), Argo Rollouts, KEDA, metrics-server | yes | yes |
| Docker/WSL memory to give | 12 GB | 6 GB (close other apps) |

Switching profiles needs `make down` first, because Kafka can't lower a topic's
replication factor in place.

### Tear down

```bash
make down
```

### All targets

| Target | What it does |
|---|---|
| `prereqs` | Check tools, Docker and memory |
| `up` | Cluster + S3 + Argo CD, then wait until all apps are Synced/Healthy (`PROFILE=lite` for 8 GB) |
| `demo` | Insert an order and time how long it takes to land in S3 |
| `scale-demo` | Burst load and watch KEDA scale `orders-consumer` on Kafka lag |
| `rightsizing` / `goldilocks` | VPA recommendations in the terminal / the Goldilocks dashboard |
| `slo` | Freshness SLI, p50/p95/p99 probe latency and error budget, from Prometheus (`WINDOW=1h`) |
| `chaos` | Run one Chaos Mesh experiment (`EXPERIMENT=<name>`) and write a measured report to `chaos/reports/` |
| `dr-test` | Back up `orders`, delete the namespace, restore it; measure RTO/RPO, check data and CDC; report in `docs/dr/` |
| `grafana-password` | Print the Grafana admin password |
| `alerts-discord` / `alerts-slack` | Send alerts to a chat webhook (URL stored as a Secret, not in git) |
| `status` | Nodes, Argo CD apps, unhealthy pods, S3 health |
| `down` | Delete the cluster and everything in it |
| `images` | Build our images locally and scan them with the CI gates (the cluster never runs local builds) |
| `test` | orders-api unit tests |
| `lint` | `terraform fmt`/`validate` (local and AWS stacks), `tflint` (with the AWS ruleset), `helm lint`, `kustomize build`, `shellcheck`, `promtool` rule checks + unit tests, embedded-config YAML |
| `argocd-password` | Print the Argo CD admin password |
| `s3-credentials` | Print `export` lines for the S3 admin credentials |

## Repository layout

```text
.
├── Makefile                    # entry points (make help)
├── .github/workflows/          # ci-app (build/scan/SBOM/sign), ci-iac (IaC + secrets scanning), release
├── terraform/
│   ├── local/cluster/          # stack 1: kind + SeaweedFS + S3 identities (local state)
│   ├── local/bootstrap/        # stack 2: Argo CD + root app (state in S3)
│   └── aws/                    # validate-only: modules (vpc, eks, irsa, s3-bucket) + envs/example
├── gitops/
│   ├── bootstrap/              # app-of-apps Helm chart: one Application per entry, sync waves
│   ├── platform/               # namespaces, postgres (CNPG), kafka (base + lite overlay), policies (Kyverno), rightsizing (VPAs)
│   └── workloads/              # kafka-connect (base + lite: connectors, RBAC, JMX metrics), cdc-prober
├── charts/orders-api/          # hand-written Helm chart: Rollout canary, analysis, services, loadgen, KEDA-scaled consumer
├── apps/orders-api/            # Python service, load generator, tests, Dockerfile
├── images/kafka-connect/       # Connect image: Strimzi + Debezium + Aiven S3 sink
├── chaos/                      # Chaos Mesh experiments + reports/ from real runs
├── observability/              # PodMonitors, SLO + alert rules (with promtool tests), dashboards, receivers
├── scripts/                    # bootstrap, teardown, demo, scale-demo, measure-lag (make slo), rightsizing, chaos-run, dr-test, checks
└── docs/
    ├── architecture.md
    ├── decisions/              # ADRs 0001–0016
    ├── runbooks/               # one per alert, linked from each alert's runbook_url
    ├── dr/                     # DR drill reports (make dr-test)
    └── postmortems/            # from real failure-injection runs (Phase 6)
```

## Design principles

- **Zero cost, laptop-first.** Free and open-source tools only; nothing needs a
  credit card. That's why the Aiven S3 sink is used instead of Confluent's.
- **Pinned versions everywhere.** No `latest` tags: charts, images, providers,
  the kind node image (by digest), and connector downloads (by SHA-256).
- **No secrets in git.** Credentials are generated at bootstrap by Terraform
  and CloudNativePG. Kafka Connect reads them at runtime through RBAC scoped
  to two named Secrets ([ADR 0008](docs/decisions/0008-cdc-credentials.md)).
- **Least privilege.** The S3 sink's identity can only touch its own bucket.
  App pods run as non-root with read-only root filesystems.
- **Only signed images from our CI run.** Kyverno verifies cosign keyless
  signatures from this repo's workflows, rejects `:latest`, and requires
  requests and limits on every container ([ADR 0009](docs/decisions/0009-supply-chain.md)).
- **Everything is scanned.** Secrets (gitleaks, full history), IaC (Checkov,
  Trivy, tflint) and images (Trivy, with path-scoped, expiring waivers).
  GitHub Actions are pinned to commit SHAs.
- **Measure what users feel.** The SLO's indicator is a black-box probe through
  the whole pipeline, and the alert rules are unit-tested with promtool
  ([ADR 0011](docs/decisions/0011-observability-and-slo.md)).
- **Scale on the cause, size from evidence.** The consumer scales on Kafka lag
  (KEDA), not CPU. Requests and limits come from VPA measurements, applied as
  reviewed changes ([ADR 0012](docs/decisions/0012-keda-lag-autoscaling.md),
  [ADR 0013](docs/decisions/0013-rightsizing-and-lite-profile.md)).
- **Idempotent scripts** with `set -euo pipefail`.
- **Cloud-ready, not cloud-billed.** The AWS modules are linted and
  policy-checked in CI like the rest of the code, but never applied
  ([ADR 0016](docs/decisions/0016-aws-ready-iac.md)).

## On AWS (validate-only)

[`terraform/aws/`](terraform/aws/README.md) shows how this platform would map
onto AWS. Modules for a 3-AZ VPC, EKS, IRSA roles and S3 buckets, plus an
example stack that wires them together. **It has never been applied.** CI runs
`fmt`, `validate`, tflint with the AWS ruleset, Checkov and Trivy on it, and
nothing needs an AWS account. Design choices and every Checkov skip are in
[ADR 0016](docs/decisions/0016-aws-ready-iac.md).

| On kind (runs here) | On AWS (example stack) |
|---|---|
| kind, 3 nodes | EKS 1.35 in a 3-AZ VPC, 3 × m6i.large managed nodes, private API endpoint, KMS-encrypted Secrets |
| SeaweedFS buckets | S3: SSE-KMS, versioning, TLS-only, access logs, lifecycle; Object Lock on backups |
| S3 access keys in Kubernetes Secrets | IRSA: one IAM role per service account (Kafka Connect writes, prober reads, Velero backs up), no static keys |
| Velero with Kopia file copies | Velero with EBS volume snapshots (velero-plugin-for-aws) |

### What I'd do in production on AWS

These are the next steps, not things this repo has built or tested:

- **Postgres:** Amazon RDS / Aurora PostgreSQL with logical replication
  (`rds.logical_replication=1`), or keep CloudNativePG on EKS with WAL
  archiving to S3 for point-in-time recovery. Either way, alert on replication
  slot lag, because a stuck slot fills the disk.
- **Kafka:** Amazon MSK (or MSK Connect for Debezium and the S3 sink) to hand
  off broker operations, or keep Strimzi with brokers spread across 3 AZs
  (rack awareness) on gp3 volumes. The choice depends on team skills and cost.
- **Secrets:** AWS Secrets Manager with External Secrets Operator, instead of
  Secrets generated at bootstrap; rotate the Debezium user's password.
- **Nodes and ingress:** Karpenter for node autoscaling (Spot for the
  stateless consumers), the AWS Load Balancer Controller with ACM certificates
  in place of the localhost port mappings, and PodDisruptionBudgets for
  everything stateful.
- **Data protection:** S3 cross-region replication for `cdc-events` and the
  backups, Object Lock in compliance mode for prod backups, AWS Backup or
  Velero EBS snapshots on a schedule, and the DR drill (`make dr-test`) run
  monthly against a staging cluster, with RTO and RPO tracked over time.
- **Delivery:** separate accounts per environment (AWS Organizations, SSO),
  GitHub Actions deploying through OIDC-federated roles (no access keys),
  `terraform plan` on every PR with a manual approval for `apply`, and
  Argo CD pointing at per-environment overlays.
- **Security and observability:** GuardDuty (including EKS runtime
  monitoring), Security Hub, CloudTrail to a locked-down log account, and
  Amazon Managed Prometheus and Grafana, or the same kube-prometheus-stack with
  long-term storage in S3 (Thanos or Mimir). The SLOs, alerts and runbooks
  carry over as they are.
- **Cost:** VPC endpoints for S3 (already in the example) and ECR, so image
  pulls and CDC writes don't pay NAT gateway charges. Use one NAT gateway in
  dev and one per AZ in prod, and add budgets and anomaly alerts per account.

## Record a demo GIF

No GIF is committed yet. One will be added only when it is recorded from a real
run. To record one, use [asciinema](https://asciinema.org/) (terminal) and
[agg](https://github.com/asciinema/agg) to turn it into a GIF. Any screen
recorder also works for the Grafana part.

```bash
asciinema rec demo.cast -c "make demo && make slo"
```

```bash
agg demo.cast docs/images/demo.gif
```

A good 60–90 s story:
1. `make status`: all apps Synced/Healthy.
2. `make demo`: an insert reaches S3 in seconds.
3. `make chaos EXPERIMENT=connect-worker-kill` while the Grafana *CDC pipeline
   & freshness SLO* dashboard shows the stall and recovery.
4. The end of a `make dr-test` report.

Then add it near the top of this README as
`![demo](docs/images/demo.gif)`.

## Troubleshooting

**Port 8080, 8081, 3000 or 8333 already in use.** Override the host ports:

```bash
export TF_VAR_argocd_host_port=18080 TF_VAR_orders_api_host_port=18081 TF_VAR_grafana_host_port=13000 TF_VAR_s3_host_port=18333
```

`make up` points the S3 backend at the chosen port. Run `make demo` with
`ORDERS_API_URL=http://127.0.0.1:18081`.

**`make up` times out with apps `Progressing`.** It's usually memory. Check
`kubectl --context kind-streamline get pods -A` for `Pending` or
`OOMKilled` pods, and give Docker/WSL more memory.

**A pod is rejected by Kyverno** (`admission webhook ... denied the request`).
The message names the policy. `verify-image-signatures` means the image was
not signed by this repo's CI (e.g. a local build, or a fork whose CI has not
published images yet). `require-requests-limits` and `disallow-latest-tag`
say what to fix.

**An alert fired.** Its `runbook_url` points to
[docs/runbooks](docs/runbooks/README.md). Start with the Grafana dashboard
**CDC pipeline & freshness SLO**, which shows each hop of the pipeline.

**A connector is not Ready.**

```bash
kubectl --context kind-streamline -n streaming get kafkaconnector orders-postgres-source -o yaml
```

The status shows the task error. Connectors restart themselves with backoff.

**kubelet fails with "kubelet is configured to not run on a host using cgroup v1".**
Kubernetes 1.35+ refuses cgroup v1 by default. `make prereqs` warns when it
sees a cgroup v1 host. Upgrading the host to cgroup v2 is the real fix (on
WSL: `wsl --update`). To opt in anyway, create a git-ignored
`terraform/local/cluster/host.auto.tfvars`:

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

**Behind a TLS-intercepting corporate proxy.** For image builds, set
`EXTRA_CA_BUNDLE=/path/to/ca.pem`. For Argo CD, pass extra Helm values (for
example `repoServer.env` with `HTTPS_PROXY`) through the `argocd_extra_values`
variable of `terraform/local/bootstrap`.

## Results

Numbers come only from real runs. All of them were measured on a Linux VM with
4 vCPU / 16 GB, unless noted otherwise.

| Metric | Value |
|---|---|
| **DR drill RTO** (`make dr-test`: restore started → orders-api serving restored data, includes CDC rewind; [report](docs/dr/20261203T101317Z-dr-test.md)) | **36.8 s**; Velero restore 15.4 s; all 3,412 backed-up orders restored; insert → S3 after the restore 6.3 s |
| DR drill RPO (namespace deleted 30 s after the backup) | 58 orders lost from Postgres (their events are still in Kafka and S3); RPO = time since the last backup |
| DR backup cost (Postgres fenced for a consistent copy) | 32.7 s of write downtime; backup 6.7 s for 234 MB of pgdata |
| Chaos: kill the Kafka Connect worker ([report](chaos/reports/20261203T093324Z-connect-worker-kill.md)) | CDC stalled ~45 s (max freshness 44.7 s vs 9.8 s baseline), back to baseline +31 s, 0 of 60 probes lost, 0 over the 60 s SLO. **No alert fires**: the stall stays under the SLO |
| Chaos: kill one of 3 Kafka nodes ([report](chaos/reports/20261203T093850Z-kafka-broker-kill.md)) | no measurable impact (max freshness 8.4 s vs 8.8 s baseline), node ready again after 23 s, 0 probes lost |
| `make up` from scratch → all 21 apps Synced/Healthy (Phase 6, full, images pre-cached, 2026-12-03); `make demo` afterwards 2.2 s | 656 s |
| `make up` from scratch → all 18 apps Synced/Healthy (Phase 5, full, images pre-cached, 2026-12-02) | 523 s |
| `PROFILE=lite make up` from scratch → all 12 apps Synced/Healthy (2 kind nodes) | 337 s |
| Memory, full profile (3 nodes, under load) | ~9.3 GiB (`docker stats`); pods' working set ~7.5 GiB |
| Freshness SLI over 30 min including a 40 orders/s burst (full) | 100% within 60 s; p50 7.8 s, **p99 56.6 s**: the burst brings the tail close to the threshold |
| Memory, lite profile (2 nodes, under load) | ~6.3 GiB by `docker stats` (includes reclaimable page cache); pods' working set 4.4 GiB |
| Lite profile capped at 6 GiB (nodes limited to 2.5 + 3.5 GiB) for ~11 min: `make demo` ×3, `make scale-demo` ×2 | passed: no OOM kills, evictions or restarts; usage ~5.1–5.2 GiB |
| KEDA burst, full profile (`make scale-demo`, 40 orders/s for 180 s, ~7,120 orders) | scale-out 1 → 3 after 16–32 s (4 runs); back to 1 after 285–292 s |
| KEDA burst, lite profile | scale-out after 10–21 s; back to 1 after 282 s |
| VPA findings applied | Kafka Connect ran at ~97% of its memory limit (raised); 2 operators near limits; small apps over-requested ([ADR 0013](docs/decisions/0013-rightsizing-and-lite-profile.md)) |
| `make up` from scratch → all 14 apps Synced/Healthy (Phase 4, images pre-cached, 2026-12-01) | 470 s |
| Memory of the 3 kind nodes, full Phase 4 with load running | ~9.5 GiB (`docker stats`); pods' working set ~7.4 GiB, of which monitoring ~0.9 GiB and the API server ~1.6 GiB |
| Freshness SLI, healthy (`make slo`, 45 min, 151 probes) | 100% within 60 s; p50 7.2 s, p95 14.9 s, p99 48.7 s |
| End-to-end latency, API insert → object in S3 (Phase 4, `make demo`, 3 runs) | 6.2–10.2 s |
| Object store outage → freshness page fires (120 s probe timeout, after a clean 15-min baseline) | 6 min 32 s; resolved 8 min 2 s after restore ([ADR 0011](docs/decisions/0011-observability-and-slo.md)) |
| Object store outage → freshness page fires (first run, 300 s timeout, window already holding bad probes) | 7 min 16 s; resolved 5 min 31 s after restore |
| Canary 0.3.0 → 0.3.1 with Prometheus error-rate analysis | AnalysisRun Successful (smoke test "ready", canary 5xx ratio 0) |
| `make up` from scratch → all 11 apps Synced/Healthy (Phase 3, images pre-cached, 2026-12-01) | 327 s |
| Memory of the 3 kind nodes, full Phase 3 with load running | ~7.4 GiB |
| End-to-end latency, API insert → object in S3 (Phase 3, `make demo`, 3 runs) | 8.2–12.3 s |
| Canary release 0.1.0 → 0.2.0 (sync → fully promoted, analysis passed) | ~87 s |
| Kyverno admission: unsigned image / `:latest` / no limits / CI-signed image | denied / denied / denied / admitted, pinned to digest |
| `make up` from scratch → all 8 apps Synced/Healthy (Phase 2, images pre-cached, 2026-11-30) | 332 s |
| `make up` re-run (no changes) | 41 s, 0 resources changed |
| End-to-end latency, API insert → object in S3 (`make demo`, 6 runs) | 4.1–10.3 s, which fits the 10 s sink commit interval |
| Memory of the 3 kind nodes, full Phase 2 with load running | ~6.1 GiB |
| End-to-end latency, API insert → object in S3 (`make demo`, 1 run, Windows 11 laptop, WSL2 + Docker Desktop, 16 GB) | 6.55 s |
| Argo CD self-heal of a deleted object (Phase 1) | ~2 s |
| `terraform/aws` static checks (Phase 7): `fmt`, `validate` (all 7 stacks), tflint + AWS ruleset, Checkov, Trivy config | all pass, 0 Checkov failures (inline skips with reasons: [ADR 0016](docs/decisions/0016-aws-ready-iac.md)); a planted invalid instance type is caught by tflint. Never applied to AWS |
| `make up` from scratch on a laptop (cold image pulls) | TODO(measure) |
| Lite profile on a real 8 GB laptop | TODO(measure) |
| Chaos: 200 ms ± 50 ms network delay to the Postgres primary for 3 min (Windows 11 laptop, WSL2 + Docker Desktop, 16 GB) | no CDC impact: max freshness 10.2 s vs 10.3 s baseline, 0 of 60 probes lost, 0 over the 60 s SLO; slowest API insert 0.74 s (each insert makes several round trips to Postgres); no alert |
