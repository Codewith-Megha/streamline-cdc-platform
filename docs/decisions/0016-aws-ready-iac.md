# 0016 — AWS-ready Terraform modules, validate-only

- **Status:** Accepted
- **Date:** 2026-12-04

## Context

The platform runs on kind at zero cost. A reviewer still wants to see how it
would land on AWS: the network, the cluster, how workloads get credentials, and
where the data lives. Applying anything to AWS costs money (the EKS control
plane, NAT gateways, EC2 nodes), and the project's hard rule is **never
`terraform apply` against AWS**.

The code therefore has to be checked by tools that need no AWS account:
`terraform validate`, tflint with the AWS ruleset, and Checkov.

## Decision

1. **Hand-written modules** in `terraform/aws/modules/`: `vpc`, `eks`, `irsa`
   and `s3-bucket`. They are small enough to read in one sitting.
   `terraform-aws-modules/*` would be the usual choice in a real team, but
   wrapping them would show little about the design. Writing them shows each
   choice and lets every Checkov finding be fixed or explained in place.
2. **One example root module**, `terraform/aws/envs/example/`, maps what
   `make up` builds on kind onto AWS:

   | On kind | On AWS (example) |
   |---|---|
   | kind cluster, 3 nodes | EKS 1.35, managed node group of 3 × m6i.large in 3 AZs |
   | SeaweedFS buckets `cdc-events`, `velero` | S3 buckets, SSE-KMS, versioned, TLS-only, access-logged |
   | S3 access keys in Kubernetes Secrets | IRSA roles, so there are no long-lived keys: `streaming/cdc-connect` (write), `storage/cdc-prober` (read), `velero/velero-server` (backup and EBS snapshots) |

   It uses a partial `backend "s3" {}` and CI runs `init -backend=false`, so
   no state bucket is needed.
3. **Validate-only in CI** (`ci-iac.yml`): `fmt -check`, `validate` on every
   stack, tflint with `tflint-ruleset-aws`, Checkov and Trivy config scans.
   Nothing runs `plan` or `apply`, since even `plan` needs AWS credentials.
4. **Security defaults** that Checkov and the CIS benchmark expect:
   - private EKS API endpoint by default; `0.0.0.0/0` is rejected by variable
     validation;
   - Secrets envelope-encrypted with a customer-managed KMS key;
   - all control plane log types sent to a KMS-encrypted log group, created
     with a retention period;
   - access entries (`authentication_mode = "API"`), so no `aws-auth`
     ConfigMap, and no implicit admin for whoever runs Terraform;
   - IMDSv2 with hop limit 1 on the nodes, so pods can't use the node role;
   - VPC CNI and EBS CSI add-ons on their own IRSA roles, not the node role;
   - `upgrade_policy = STANDARD`, so the cluster never slips into paid
     extended support;
   - VPC flow logs; a default security group with no rules; an S3 gateway
     endpoint so backup and CDC traffic doesn't pay NAT charges;
   - S3: public access blocked, `BucketOwnerEnforced`, versioning, a
     lifecycle rule, and Object Lock (governance mode, 14 days) on the
     Velero bucket.
5. **Pinned versions:**
   - `hashicorp/aws` **6.74.0**, with a lock file for Linux, macOS and
     Windows. 6.75.0 was a day old when this was written.
   - tflint 0.66.0 with `tflint-ruleset-aws` **0.50.0**.
   - EKS **1.35**. It is the newest version on Checkov's supported-version list
     (CKV_AWS_339), and its standard support is not in doubt. Check before
     using it: `aws eks describe-cluster-versions --status STANDARD_SUPPORT`.
6. **Checkov skips** are inline, next to the resource, each with a reason:

   | Check | Where | Why skipped |
   |---|---|---|
   | CKV_AWS_109, CKV_AWS_111, CKV_AWS_356 | KMS key policies (vpc, eks, example) | This is AWS's default key policy: the account root administers the key, and in a key policy `"Resource": "*"` means the key itself |
   | CKV2_AWS_62 | s3-bucket | Nothing consumes S3 event notifications; the freshness prober polls the bucket |
   | CKV_AWS_144 | s3-bucket | Cross-region replication is a production step (see the README), not part of a single-region example |

## A finding: tflint `--recursive` ignored the config

While adding the AWS ruleset, a deliberately invalid instance type (`t9.huge`)
did **not** fail tflint. With `--recursive`, tflint looks for `.tflint.hcl` in
each module's directory and silently falls back to defaults when there isn't
one. So since Phase 1, CI had run neither the `recommended` preset nor any
plugin. CI and `make lint` now pass `--config` with an absolute path. With
that, the planted `t9.huge` fails as it should.

## Consequences

- Reviewers can read and lint an EKS design without anyone paying for it, but
  it has **never been applied**. Things only an apply would catch are
  untested: IAM eventual consistency, add-on version availability in a given
  region, service quotas, and AZ names.
- The AWS provider and ruleset need regular bumps, like every other pin.
- Things left out on purpose, because they belong to a real production
  rollout (see the README section *What I'd do in production on AWS*):
  Karpenter, the AWS Load Balancer Controller, External Secrets, MSK
  or Strimzi on EKS, RDS or CNPG with WAL archiving to S3, cross-region
  replication, GuardDuty, and the remote state bucket itself.
