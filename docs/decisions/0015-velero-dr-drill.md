# 0015 — Velero backups and a scripted DR drill for the orders namespace

- **Status:** Accepted
- **Date:** 2026-12-03

## Context
The stateful part of the platform that is ours is the `orders` namespace:
orders-api, the consumer and load generator, and the `orders-db` Postgres
cluster with its volume. Kafka keeps the change history and the bucket keeps
the CDC output, but the orders themselves only exist in Postgres.

A backup that has never been restored is a hope, not a plan. The drill has to
delete the namespace for real, restore it, and **measure** the recovery time
(RTO) and the data lost (RPO).

## Decision
- **Velero 1.18.5** (chart 12.2.5) with the AWS plugin v1.14.5, writing to the
  `velero-backups` bucket in SeaweedFS. It uses its own S3 identity, scoped to
  that bucket and created by Terraform with the `velero` namespace. Volume
  data is copied file by file by the node agent (Kopia), because kind has no
  volume snapshot provider. Full profile only.
- **Consistent Postgres backup:** `make dr-test` fences `orders-db`.
  CloudNativePG stops Postgres cleanly and keeps the pod and volume. Velero then
  backs up the namespace and the `pgdata` volume, and the drill unfences it.
  Writes are down for the length of the backup.
- **Restore without GitOps fighting it:** the drill pauses Argo CD auto-sync for
  the apps that own `orders` (root first), so Argo CD does not recreate an empty
  database before the restore. It resumes them at the end, or on any failure.
- **Checks, not just exit codes:** the drill fails unless the backup holds the
  `pgdata` volume, and unless every order that existed before the backup is back.
  It then resumes GitOps, waits for every app to be Synced/Healthy, and runs the
  insert → S3 check. The report goes to `docs/dr/`.

## What the first drills found
These were all real bugs, found by running the drill rather than by review:

1. Velero 1.18 copies each volume in a short-lived "hosting" pod. Those pods had
   no resource limits, so **Kyverno rejected them** and the backup failed. The
   fix is a node-agent ConfigMap with `podResources`.
2. **The Postgres volume was silently skipped.** kind's local-path provisioner
   creates `hostPath` PersistentVolumes, which Velero's file-system backup does
   not support. Velero only logged a warning and reported the backup as
   **Completed**, so the restore came back with an empty database. The fix:
   CloudNativePG puts the provisioner's `volumeType: local` annotation on its
   PVCs (`inheritedMetadata`), and `local` volumes can be backed up. The drill
   now checks for the volume explicitly.
3. The restored KEDA HPA made KEDA's webhook reject the restored ScaledObject.
   The fix: exclude HPAs from the restore and let KEDA recreate them.
4. Plain `backup` in kubectl resolves to CloudNativePG's `Backup` kind, so the
   script uses fully qualified names (`backups.velero.io`).

## Consequences
- **+** RTO and RPO are measured numbers from a real deletion (see the README
  and `docs/dr/`).
- **−** The backup costs a short write outage, because the copy is made while
  Postgres is fenced. Fine for a drill, not for hourly backups of a busy database.
- **−** The backups live in the same SeaweedFS that runs in the cluster. This
  covers losing a namespace, not losing the cluster.

## In production on AWS
- Postgres: CloudNativePG's own continuous backup (base backups plus WAL
  archiving to S3, point-in-time recovery). RPO is seconds, with no fencing.
- Velero for the Kubernetes objects and other volumes, with EBS CSI snapshots,
  writing to an S3 bucket in another region with versioning and Object Lock.
  The drill runs on a schedule against a scratch cluster.
