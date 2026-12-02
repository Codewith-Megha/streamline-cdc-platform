# 0008 — How the CDC pipeline gets its credentials

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
Kafka Connect needs the Postgres password (in namespace `orders`) and S3
credentials (in namespace `storage`). The project rule is that no secrets go
in git; Secrets are generated at bootstrap.

## Decision
- **Postgres:** CloudNativePG generates `orders/orders-db-app`.
- **S3:** Terraform generates a dedicated SeaweedFS identity, `kafka-connect`,
  which may only `Read`, `Write` and `List` the `cdc-events` bucket. It is
  stored as `storage/s3-kafka-connect`.
- Connector configs reference them as `${secrets:<ns>/<name>:<key>}`.
  Strimzi's `KubernetesSecretConfigProvider` resolves these at runtime, inside
  the Connect worker.
- RBAC (`gitops/workloads/kafka-connect/base/rbac.yaml`) lets the Connect service
  account `get` exactly those two Secrets, by name, and nothing else.

## Consequences
- **+** No secret values in git, in Argo CD, or copied between namespaces.
  Rotating a credential is a Secret update plus a connector restart.
- **+** Checked in a run:
  - The Connect identity gets HTTP 403 on the `terraform-state` bucket.
  - `kubectl auth can-i list secrets` returns `no` for the Connect service account.
- **−** Debezium connects as the database owner `orders`, given `REPLICATION`
  at bootstrap. A dedicated CDC role is the next hardening step: `REPLICATION`
  plus `SELECT` on the captured tables, with the publication pre-created by
  the owner.
- **−** The connector password in Kafka Connect's REST API is redacted, but it
  is held in the worker's memory. That is inherent to Kafka Connect.
