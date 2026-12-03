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
- **Reconnect the data path before writes resume:** writers stay at 0
  replicas until the Debezium offset matches the restored slot and the id
  sequence is past every id already published (findings 5 and 6 below).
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
5. **CDC silently skipped every change after the restore.** Debezium's offset
   lives in Kafka, which was not restored, so it was ~16 MB of WAL ahead of the
   restored replication slot. The connector stayed RUNNING and filtered out the
   new writes as already processed. `offset.mismatch.strategy: trust_slot` did
   not help (it only moves the offset forward). The fix: with the writers
   stopped, the drill stops the connector and rewinds its offset to the slot
   with Strimzi's `listOffsets`/`alterOffsets`. See the
   [postmortem](../postmortems/2026-12-03-cdc-skipped-changes-after-restore.md).
6. **Restored ids collided with published ones.** The restored sequence handed
   out ids that orders lost in the disaster had already used in S3. The drill
   now sets the sequence past the highest id found in the bucket before the
   writers start.

## Consequences
- **+** RTO and RPO are measured numbers from a real deletion (see the README
  and `docs/dr/`).
- **−** The backup costs a short write outage, because the copy is made while
  Postgres is fenced. Fine for a drill, not for hourly backups of a busy database.
- **−** Restoring Postgres is not enough for CDC: the Kafka-side state
  (connector offsets) must be made to match. The drill automates that; a
  manual restore has to repeat the same steps.
- **−** The backups live in the same SeaweedFS that runs in the cluster. This
  covers losing a namespace, not losing the cluster.

## In production on AWS
- Postgres: CloudNativePG's own continuous backup (base backups plus WAL
  archiving to S3, point-in-time recovery). RPO is seconds, with no fencing.
- CDC after a restore: a new replication slot and a fresh Debezium snapshot
  (new connector name or an incremental snapshot through the signal table),
  with downstream consumers deduplicating by primary key and LSN, rather than
  rewinding an old offset.
- Velero for the Kubernetes objects and other volumes, with EBS CSI snapshots,
  writing to an S3 bucket in another region with versioning and Object Lock.
  The drill runs on a schedule against a scratch cluster.
