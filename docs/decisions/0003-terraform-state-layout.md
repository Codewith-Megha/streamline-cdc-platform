# 0003 — Two Terraform stacks; S3 backend in the cluster after bootstrap

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
The brief asks for Terraform state to be "stored in the S3 backend after
bootstrap". That object store runs inside the kind cluster, so it has a
chicken-and-egg problem:

- The stack that creates the cluster and the object store cannot keep its
  state in that object store. The store does not exist on the first apply, and
  destroying the cluster would delete the state that describes the cluster in
  the middle of the destroy.

## Decision
Split `terraform/local` into two stacks:

| Stack | Creates | State |
|---|---|---|
| `terraform/local/cluster` | kind cluster, SeaweedFS (namespace, Secret, PVC, Deployment, Services) and the generated S3 credentials | local file (git-ignored) |
| `terraform/local/bootstrap` | Argo CD (Helm), the root app-of-apps Application | S3 backend in SeaweedFS, bucket `terraform-state`, S3-native locking |

`scripts/bootstrap.sh` applies them in order and passes the S3 credentials
between them through environment variables, never through files in git.

## Consequences
- **+** Shows a real remote backend with locking, using the same backend block
  you would point at Amazon S3.
- **+** `make down` only needs to destroy the first stack. The second stack's
  state goes away with the cluster, which is correct, because the resources it
  described are gone too.
- **−** The cluster stack's local state file holds the S3 secret key. It is
  git-ignored. On AWS this stack would not exist: the backend bucket would be
  created once, out of band, with versioning and KMS.
- Later Terraform stacks (if any) use the same backend with their own `key`.
