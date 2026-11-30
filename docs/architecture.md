# Architecture

> Status: **Phase 2 (data path)** is done. Components from later phases are
> marked *planned* and are not in the repo yet.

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

## Platform layers

```mermaid
flowchart TB
  subgraph laptop["Laptop (Docker)"]
    make["make up"] --> tf1["terraform/local/cluster<br/>(local state)"]
    make --> img["scripts/build-images.sh<br/>(orders-api, kafka-connect)"]
    make --> tf2["terraform/local/bootstrap<br/>(state in S3)"]
    subgraph kind["kind: 1 control plane + 2 workers"]
      sw["storage: SeaweedFS"]
      argo["argocd: Argo CD + root app"]
      subgraph waves["Argo CD apps, by sync wave"]
        w0["0 namespaces"] --> w1["1 cnpg-operator, strimzi-operator"]
        w1 --> w2["2 postgres, kafka"]
        w2 --> w3["3 orders-api, kafka-connect"]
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
   the buckets `terraform-state` and `cdc-events` and two identities:
   `platform-admin`, and `kafka-connect`, which is limited to `cdc-events`.
3. **`build-images.sh`** builds orders-api and the Kafka Connect image and loads
   them into kind. Phase 3 replaces this with signed images from GHCR.
4. **Bootstrap stack** (S3 state) installs Argo CD and the root Application.
5. **Argo CD** syncs in waves:

   | Wave | Applications | What they create |
   |---|---|---|
   | 0 | `namespaces` | `orders`, `streaming`, `cnpg-system`, with LimitRanges and Pod Security labels |
   | 1 | `cnpg-operator`, `strimzi-operator` | operators and their CRDs (OCI Helm charts) |
   | 2 | `postgres`, `kafka` | `orders-db` cluster; Kafka `cdc` (3 KRaft nodes) and topics |
   | 3 | `orders-api`, `kafka-connect` | API, load generator, Connect worker and the 2 connectors |

6. `wait-for-argocd.sh` blocks until every app in `gitops/bootstrap/values.yaml`
   is Synced and Healthy.

## Where things live

| Namespace | What | Managed by |
|---|---|---|
| `storage` | SeaweedFS, S3 credential Secrets | Terraform |
| `argocd` | Argo CD | Terraform (Helm) |
| `cnpg-system` | CloudNativePG operator | Argo CD (`cnpg-operator`) |
| `orders` | `orders-db` (Postgres), orders-api, orders-loadgen | Argo CD |
| `streaming` | Strimzi operator, Kafka `cdc`, Kafka Connect `cdc`, topics, connectors | Argo CD |

## Credentials

No secret value is in git. See [ADR 0008](decisions/0008-cdc-credentials.md).

| Secret | Created by | Used by |
|---|---|---|
| `orders/orders-db-app` | CloudNativePG | orders-api (`uri`), Debezium (`username`, `password`) |
| `storage/s3-kafka-connect` | Terraform | S3 sink (bucket-scoped identity) |
| `storage/seaweedfs-s3-config` | Terraform | SeaweedFS identity file |
| `argocd/argocd-initial-admin-secret` | Argo CD | you (`make argocd-password`) |

## Exposed endpoints (laptop only, bound to 127.0.0.1)

| Endpoint | URL | Auth |
|---|---|---|
| Argo CD UI / API | http://127.0.0.1:8080 | `admin` / `make argocd-password` |
| orders-api (+ OpenAPI docs) | http://127.0.0.1:8081/docs | none (local demo) |
| S3 API (SeaweedFS) | http://127.0.0.1:8333 | `make s3-credentials` |

## Planned (Phases 3–7)
- Signed images on GHCR, enforced by Kyverno.
- Argo Rollouts canary for orders-api.
- Prometheus metrics and the replication-lag SLO.
- KEDA consumer scaling, chaos experiments, Velero DR, and the AWS modules.
