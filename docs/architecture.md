# Architecture

> Status: **Phase 1 (foundation)**. Components from later phases are shown as
> *planned* and do not exist in the repo yet.

## Layers

```mermaid
flowchart TB
  subgraph laptop["Laptop (Docker)"]
    make["make up"] --> tf1["terraform/local/cluster<br/>(local state)"]
    make --> tf2["terraform/local/bootstrap<br/>(state in S3)"]

    subgraph kind["kind cluster: 1 control plane + 2 workers"]
      subgraph storage["ns: storage"]
        sw["SeaweedFS<br/>S3 API :8333"]
      end
      subgraph argocd["ns: argocd"]
        acd["Argo CD"]
        root["Application: root"]
      end
      subgraph gitops["synced from git"]
        plat["Application: platform<br/>ns data, streaming + LimitRanges"]
        wl["Application: workloads<br/>ns orders + LimitRange"]
      end
    end

    tf1 -- creates --> kind
    tf1 -- creates --> sw
    tf2 -- state + lock --> sw
    tf2 -- helm --> acd
    tf2 -- helm --> root
    root --> plat
    root --> wl
  end
  gh[("GitHub repo<br/>gitops/")] -- pulled by --> acd
```

## Bootstrap sequence (`make up`)

1. `scripts/check-prereqs.sh` checks the tool versions, that Docker is running, and the free RAM.
2. **Stack 1: `terraform/local/cluster`** (local state)
   - Creates the kind cluster. NodePorts 30080 (Argo CD) and 30333 (S3) are
     mapped to `127.0.0.1:8080` and `127.0.0.1:8333`.
   - Deploys SeaweedFS as a non-root pod with a read-only root filesystem, a
     10 Gi PVC and a generated access key. It creates the `terraform-state`
     bucket on start.
3. The script waits for the S3 endpoint, then exports the credentials as
   `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`.
4. **Stack 2: `terraform/local/bootstrap`** (S3 backend, S3-native locking)
   - Installs Argo CD with the Helm chart, Dex and notifications disabled,
     and requests/limits on every container.
   - Creates the `root` Application, which tracks this repo at the current branch.
5. Argo CD renders `gitops/bootstrap`, a Helm chart that creates the
   `platform` (sync wave 0) and `workloads` (sync wave 10) Applications.
6. `scripts/wait-for-argocd.sh` blocks until every Application is
   **Synced** and **Healthy**, and fails after 10 minutes.

## Why things live where they do

| Thing | Managed by | Why |
|---|---|---|
| kind cluster, SeaweedFS | Terraform, local state | Must exist before any remote state or GitOps ([ADR 0003](decisions/0003-terraform-state-layout.md)) |
| Argo CD, root app | Terraform, S3 state | Argo CD can't install itself; everything after it is GitOps |
| Everything else | Argo CD from `gitops/` | Single source of truth, drift correction ([ADR 0004](decisions/0004-argocd-app-of-apps.md)) |

## Target data path (Phases 2–6, planned)

```mermaid
flowchart LR
  api["orders-api"] --> pg[("Postgres<br/>CloudNativePG")]
  pg -- WAL / logical replication --> dbz["Kafka Connect<br/>Debezium source"]
  dbz --> k[("Kafka<br/>Strimzi KRaft")]
  k --> s3sink["Kafka Connect<br/>S3 sink"] --> sw[("SeaweedFS<br/>S3 bucket")]
  k --> consumer["consumer<br/>KEDA-scaled on lag"]
```

## Exposed endpoints (laptop only, bound to 127.0.0.1)

| Endpoint | URL | Auth |
|---|---|---|
| Argo CD UI / API | http://127.0.0.1:8080 | `admin` / `make argocd-password` |
| S3 API (SeaweedFS) | http://127.0.0.1:8333 | `make s3-credentials` |
