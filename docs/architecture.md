# Architecture

> Status: all seven phases are done. Everything below runs locally on kind,
> except the AWS mapping at the end, which is validate-only and never applied.

## Data path

```mermaid
flowchart LR
  lg["orders-loadgen<br/>~2 orders/s"] --> api["orders-api<br/>FastAPI ×2"]
  you["you / make demo<br/>127.0.0.1:8081"] --> api
  api -- "INSERT / UPDATE" --> pg[("Postgres 18<br/>CloudNativePG<br/>wal_level=logical")]
  pg -- "WAL via pgoutput<br/>slot debezium_orders" --> src["Debezium source<br/>(Kafka Connect)"]
  src --> topic[("Kafka topic<br/>cdc.public.orders<br/>3 partitions, RF 3")]
  topic --> sink["Aiven S3 sink<br/>(Kafka Connect)"]
  sink -- "jsonl.gz every ~10 s" --> s3[("SeaweedFS<br/>s3://cdc-events")]
```

Each change becomes one JSON line in S3, holding the full Debezium envelope:

```json
{"key": {"id": 526}, "offset": …, "timestamp": "2026-11-30T19:01:09.834Z",
 "value": {"op": "c", "before": null,
           "after": {"id": 526, "customer_id": "demo-…", "amount_cents": 4200, "status": "created", …},
           "source": {"lsn": 50352968, "txId": 1575, "table": "orders", …}}}
```

`op` is `r` for a snapshot read, `c` for create, `u` for update and `d` for
delete. `REPLICA IDENTITY FULL` on the table makes `before` hold the whole
old row for updates.

Objects are stored as `s3://cdc-events/cdc.public.orders/dt=YYYY-MM-DD/hr=HH/<partition>-<start offset>.jsonl.gz`
(Hive-style partitions, in UTC).

## Observability and the freshness SLO

```mermaid
flowchart LR
  prober["cdc-prober (storage ns)<br/>order every 15 s"] -- "POST /orders" --> api["orders-api"]
  api --> pg[("Postgres")] --> dbz["Debezium"] --> k[("Kafka")] --> sink["S3 sink"] --> s3[("s3://cdc-events")]
  prober -- "list/get (read-only identity)" --> s3
  prober -- "cdc_probe_* metrics" --> prom[("Prometheus")]
  api -- "http_requests_* (by pod-template hash)" --> prom
  dbz -- "JMX: lag behind source" --> prom
  sink -- "JMX: records-lag, task state" --> prom
  k -- "JMX: replication health" --> prom
  pg -- "CNPG exporter: slot WAL" --> prom
  prom -- "SLO + cause alerts" --> am["Alertmanager<br/>(Discord/Slack optional)"]
  prom --> graf["Grafana<br/>dashboards from git"]
  prom -- "canary 5xx ratio" --> ro["Argo Rollouts analysis"]
```

| Piece | Where |
|---|---|
| SLO: 99% of changes in S3 within 60 s | `observability/rules/slo-cdc-freshness.yaml` (recording rules + multi-window burn-rate alerts in one group) |
| Cause alerts (7) | `observability/rules/cdc-pipeline-alerts.yaml`, each with a runbook in `docs/runbooks/` |
| Rule unit tests | `observability/rules/tests/` (`promtool test rules`, run by `make lint` and CI) |
| Dashboards | `observability/dashboards/*.json`, loaded by Grafana's sidecar |
| Scrape targets | `observability/monitors/` (Strimzi, CNPG, prober) + the orders-api chart's PodMonitor |
| Exporter configs | `gitops/platform/kafka/base/metrics.yaml`, `gitops/workloads/kafka-connect/base/metrics.yaml`, `gitops/platform/postgres/monitoring-queries.yaml` |

See [ADR 0011](decisions/0011-observability-and-slo.md) for the design and a
measured outage timeline.

## Autoscaling, right-sizing and profiles

```mermaid
flowchart LR
  k[("Kafka<br/>cdc.public.orders, 3 partitions")] --> c["orders-consumer<br/>1–3 replicas"]
  keda["KEDA kafka scaler"] -- "reads group lag<br/>from the brokers" --> k
  keda -- "HPA: ceil(lag/100), max 3" --> c
  ms["metrics-server"] --> vpa["VPA recommender<br/>(updateMode Off)"]
  gl["Goldilocks"] -- "creates VPAs for<br/>Deployments, Rollouts" --> vpa
  vpa -- "advice: make rightsizing" --> git[("git: requests/limits")]
```

| Piece | Where |
|---|---|
| Consumer + ScaledObject | `charts/orders-api/templates/consumer.yaml` |
| KEDA, metrics-server, VPA, Goldilocks | apps in `gitops/bootstrap/values.yaml` (wave 1–2) |
| VPAs for operator-managed workloads | `gitops/platform/rightsizing/vpas.yaml` |
| Profiles (`full`, `lite`) | `profile` in `gitops/bootstrap/values.yaml`, per-app `profiles:` and `lite:`; Kafka/Connect overlays in `*/lite/` |

See [ADR 0012](decisions/0012-keda-lag-autoscaling.md) and
[ADR 0013](decisions/0013-rightsizing-and-lite-profile.md).

## Supply chain and delivery

```mermaid
flowchart LR
  dev["git push"] --> ciapp["ci-app<br/>pytest · build · Trivy gate<br/>Syft SBOM · push sha-tag<br/>cosign keyless sign + attest"]
  dev --> ciiac["ci-iac<br/>gitleaks · tf fmt/validate · tflint<br/>Checkov · Trivy config · lint"]
  ciapp --> ghcr[("GHCR<br/>image + signature + SBOM")]
  ciapp -. "Fulcio cert,<br/>Rekor entry" .-> sig[("Sigstore")]
  bump["PR: bump tag@digest<br/>gitops/bootstrap/values.yaml"] --> argo["Argo CD"]
  argo --> kyv{"Kyverno admission"}
  kyv -- "verify signature<br/>(GHCR + Sigstore)" --> ghcr
  kyv -- "admit, pin digest" --> ro["Argo Rollouts canary<br/>50% → smoke test → 30 s → 100%"]
  tag["tag vX.Y.Z"] --> rel["release: verify,<br/>re-tag same digest"] --> ghcr
```

- **Build once, promote by digest:** CI publishes `sha-<commit>`. Git pins
  `tag@digest`. A release adds a version tag to the *same* digest.
- **Admission policies** (`gitops/platform/policies/`):
  - signed images only, for `ghcr.io/codewith-megha/*`;
  - requests and limits required on every container;
  - no `:latest` or untagged images.

  See [ADR 0009](decisions/0009-supply-chain.md).
- **Canary** (`charts/orders-api`): see [ADR 0010](decisions/0010-argo-rollouts-canary.md).

## Platform layers

```mermaid
flowchart TB
  subgraph laptop["Laptop (Docker)"]
    make["make up"] --> tf1["terraform/local/cluster<br/>(local state)"]
    make --> tf2["terraform/local/bootstrap<br/>(state in S3)"]
    subgraph kind["kind: 1 control plane + 2 workers"]
      sw["storage: SeaweedFS"]
      argo["argocd: Argo CD + root app"]
      subgraph waves["Argo CD apps, by sync wave"]
        w0["0 namespaces"] --> w1["1 operators, argo-rollouts, kyverno,<br/>monitoring, keda, metrics-server, vpa,<br/>cert-manager, velero"]
        w1 --> w2["2 policies, observability, goldilocks,<br/>postgres, kafka, chaos-mesh"]
        w2 --> w3["3 orders-api + consumer (chart), kafka-connect,<br/>cdc-prober, rightsizing"]
      end
    end
    tf1 --> kind
    tf1 --> sw
    tf2 -- "state + lock" --> sw
    tf2 --> argo
    argo --> waves
  end
  gh[("GitHub: gitops/")] --> argo
  oci[("OCI charts:<br/>ghcr.io, quay.io")] --> argo
```

## Bootstrap sequence (`make up`)

1. `check-prereqs.sh` checks tools, Docker and free memory.
2. **Cluster stack** (local state) creates kind and SeaweedFS. SeaweedFS gets
   the buckets `terraform-state`, `cdc-events` and `velero-backups`, and
   bucket-scoped identities: `kafka-connect` (`cdc-events`), `cdc-prober`
   (read-only `cdc-events`) and `velero` (`velero-backups`), plus `platform-admin`.
3. **Bootstrap stack** (S3 state) installs Argo CD and the root Application.
4. **Argo CD** syncs in waves. Our images are pulled from GHCR, already built and signed by CI:

   | Wave | Applications | What they create |
   |---|---|---|
   | 0 | `namespaces` | `orders`, `streaming`, `cnpg-system`, with LimitRanges and Pod Security labels |
   | 1 | `cnpg-operator`, `strimzi-operator`, `argo-rollouts`, `kyverno`, `keda`, `metrics-server`; full only: `monitoring`, `vpa`, `cert-manager`, `velero` | operators, controllers, kube-prometheus-stack, backup server and their CRDs (Helm charts) |
   | 2 | `policies`, `postgres`, `kafka`; full only: `observability`, `goldilocks`, `chaos-mesh` | Kyverno policies; `orders-db`; Kafka `cdc` (3 KRaft nodes) and topics; rules, dashboards, monitors; Goldilocks; Chaos Mesh |
   | 3 | `orders-api`, `kafka-connect`; full only: `cdc-prober`, `rightsizing` | API Rollout, load generator and KEDA-scaled consumer (chart); Connect worker and the 2 connectors; SLI prober; VPAs |

5. `wait-for-argocd.sh` blocks until every app in `gitops/bootstrap/values.yaml`
   is Synced and Healthy.

## Where things live

| Namespace | What | Managed by |
|---|---|---|
| `storage` | SeaweedFS, S3 credential Secrets | Terraform |
| `storage` | cdc-prober (needs the read-only S3 Secret generated here) | Argo CD (`cdc-prober`) |
| `monitoring` | Prometheus, Alertmanager, Grafana, kube-state-metrics, node-exporter; our rules/dashboards | Argo CD (`monitoring`, `observability`) |
| `keda` | KEDA operator, metrics API server, webhooks | Argo CD (`keda`) |
| `rightsizing` | VPA recommender, Goldilocks controller + dashboard | Argo CD (`vpa`, `goldilocks`, `rightsizing`) |
| `argocd` | Argo CD | Terraform (Helm) |
| `cnpg-system` | CloudNativePG operator | Argo CD (`cnpg-operator`) |
| `orders` | `orders-db` (Postgres), orders-api (Rollout), orders-loadgen, orders-consumer (KEDA) | Argo CD |
| `kyverno` | Kyverno admission and reports controllers | Argo CD (`kyverno`, `policies`) |
| `argo-rollouts` | Argo Rollouts controller | Argo CD (`argo-rollouts`) |
| `streaming` | Strimzi operator, Kafka `cdc`, Kafka Connect `cdc`, topics, connectors | Argo CD |
| `cert-manager` | cert-manager (issues Chaos Mesh's certificates) | Argo CD (`cert-manager`) |
| `chaos-mesh` | Chaos Mesh controller and one `chaos-daemon` per node | Argo CD (`chaos-mesh`); experiments in `chaos/` are applied by `make chaos`, not synced |
| `velero` | Velero server and node agents (Kopia file-system backup) | Argo CD (`velero`); namespace and S3 Secret by Terraform |

## Credentials

No secret value is in git. See [ADR 0008](decisions/0008-cdc-credentials.md).

| Secret | Created by | Used by |
|---|---|---|
| `orders/orders-db-app` | CloudNativePG | orders-api (`uri`), Debezium (`username`, `password`) |
| `storage/s3-kafka-connect` | Terraform | S3 sink (bucket-scoped identity) |
| `storage/s3-cdc-prober` | Terraform | cdc-prober (read-only, bucket-scoped) |
| `velero/velero-s3` | Terraform | Velero (bucket-scoped to `velero-backups`) |
| `monitoring/grafana` | Grafana chart | you (`make grafana-password`) |
| `monitoring/alertmanager-discord` / `-slack` (optional) | you (`make alerts-*`) | Alertmanager receivers |
| `storage/seaweedfs-s3-config` | Terraform | SeaweedFS identity file |
| `argocd/argocd-initial-admin-secret` | Argo CD | you (`make argocd-password`) |

## Exposed endpoints (laptop only, bound to 127.0.0.1)

| Endpoint | URL | Auth |
|---|---|---|
| Argo CD UI / API | http://127.0.0.1:8080 | `admin` / `make argocd-password` |
| Grafana | http://127.0.0.1:3000 | `admin` / `make grafana-password` |
| orders-api (+ OpenAPI docs) | http://127.0.0.1:8081/docs | none (local demo) |
| S3 API (SeaweedFS) | http://127.0.0.1:8333 | `make s3-credentials` |

## Reliability: chaos experiments and the DR drill (full profile)

- **Chaos** ([ADR 0014](decisions/0014-chaos-mesh-and-cert-manager.md)):
  `make chaos EXPERIMENT=<name>` applies one experiment from `chaos/`, sends a
  probe order every 5 s through orders-api, finds when each one lands in S3,
  samples the target pods and firing alerts, removes the fault, and writes a
  report to `chaos/reports/`.
- **DR** ([ADR 0015](decisions/0015-velero-dr-drill.md)): `make dr-test`
  pauses Argo CD auto-sync for the apps that own `orders`, fences Postgres for
  a consistent Velero backup, deletes the namespace, restores it, and measures
  RTO and RPO. Before writes resume it rewinds the Debezium offset to the
  restored replication slot and moves the id sequence past every id already in
  S3 ([postmortem](postmortems/2026-12-03-cdc-skipped-changes-after-restore.md)).
  It ends with an insert → S3 check and writes a report to `docs/dr/`.

## On AWS: validate-only modules (Phase 7)

`terraform/aws/` maps this platform onto AWS
([ADR 0016](decisions/0016-aws-ready-iac.md),
[terraform/aws/README.md](../terraform/aws/README.md)). CI lints it and
nothing ever applies it.

```mermaid
flowchart LR
  subgraph vpc["VPC: 3 AZs, private + public subnets"]
    subgraph eks["EKS 1.35: private endpoint, KMS Secrets, access entries"]
      connect["Kafka Connect<br/>SA streaming/cdc-connect"]
      prober["cdc-prober<br/>SA storage/cdc-prober"]
      velero["Velero<br/>SA velero/velero-server"]
    end
    gw["S3 gateway endpoint"]
  end
  oidc{{"EKS OIDC provider"}}
  connect -- "IRSA: write" --> cdc[("S3 cdc-events<br/>SSE-KMS, versioned")]
  prober -- "IRSA: read" --> cdc
  velero -- "IRSA: backup + EBS snapshots" --> bk[("S3 velero-backups<br/>Object Lock 14 d")]
  oidc -. "trusts one SA per role" .-> connect & prober & velero
  cdc & bk -- "access logs" --> logs[("S3 access-logs<br/>SSE-S3")]
  gw -.- cdc & bk
```

The kind version gives SeaweedFS access keys to pods as Kubernetes Secrets. On
AWS each workload gets an IAM role through IRSA instead, scoped to one service
account and one bucket, so there are no long-lived keys.
