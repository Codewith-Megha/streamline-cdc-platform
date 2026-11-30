# 0002 — SeaweedFS instead of MinIO for S3-compatible storage

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
The original design used MinIO as the in-cluster S3 store for: the Terraform
state backend, the Kafka Connect S3 sink (CDC events), and Velero backups.
When Phase 1 was built (November 2026), MinIO did not meet the project's hard
constraints:

- MinIO stopped publishing community binaries and container images in late
  2025, and the community repository is in maintenance mode, with no security
  fixes.
- `minio/minio` and `minio/mc` no longer exist on Docker Hub. On quay.io,
  `minio/minio` carries only a `latest` tag, and the project forbids `:latest`
  because it cannot be pinned.
- The Bitnami MinIO image and chart moved behind a paid subscription.
- Building MinIO from source would mean shipping an unmaintained AGPL server
  that we would have to patch ourselves.

Candidates: SeaweedFS (Apache-2.0), Garage (AGPL-3.0), RustFS (Apache-2.0,
still a release candidate), MinIO built from source.

## Decision
Use **SeaweedFS** (`chrislusf/seaweedfs:4.55`) in `weed mini` mode: master,
volume, filer and S3 gateway in a single pod.

## Consequences
- **+** Actively maintained, Apache-2.0 licensed, with pinned version tags on Docker Hub.
- **+** Small footprint: about 30 MB RSS when idle in our test. TODO(measure) under load.
- **+** Verified to work as a Terraform S3 backend, including S3-native state
  locking (`use_lockfile`, which relies on conditional writes).
- **+** Broad S3 API coverage (multipart, versioning, tagging), which the Kafka
  Connect S3 sink and Velero's AWS plugin need. These are verified in Phases 2 and 6.
- **−** Less familiar to interviewers than MinIO, so this ADR explains why.
- **−** `weed mini` is single-node and has no erasure coding. That is acceptable
  for a laptop; in AWS it would be replaced by Amazon S3 (see `terraform/aws`).
- Any S3-compatible store can be swapped in: consumers only see an endpoint
  URL, a bucket and an access key pair.
