# 0006 — CloudNativePG for Postgres

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
orders-api needs Postgres with logical replication enabled for Debezium.
It should be managed like a production database: declarative, with generated
credentials, and ready for backups and failover later.

Options: CloudNativePG, Zalando postgres-operator, Crunchy PGO, Bitnami chart.

## Decision
Use **CloudNativePG 1.30.2** (operator from its OCI Helm chart) with a
**PostgreSQL 18.7** `Cluster` (`orders-db`) in the `orders` namespace, next to
the app that owns it:

- `wal_level=logical` and `max_slot_wal_keep_size=1GB`, so a stalled
  replication slot can't fill the disk.
- One instance on the laptop.
- The bootstrap creates database and owner `orders`. CloudNativePG generates
  the credentials in the Secret `orders-db-app`.

## Consequences
- **+** CNCF project, Apache-2.0, Kubernetes-native (no Patroni or StatefulSet).
  It has built-in backup to S3, which can be added later for DR.
- **+** The app consumes the generated `uri` key directly, so no password ever
  appears in git.
- **−** A single instance has no high availability. Production would run 3
  instances with synchronous replication. Logical replication slots must then
  survive failover (CloudNativePG supports slot synchronisation).
- The database lives in the app's namespace (one database per service), so
  orders-api can read its Secret without copying it across namespaces.
