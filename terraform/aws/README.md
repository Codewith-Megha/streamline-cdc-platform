# terraform/aws — AWS-ready modules (validate-only)

> **Never applied.** CI runs `terraform fmt`, `terraform validate`, tflint
> (with the AWS ruleset) and Checkov on this directory. Nothing in this repo
> runs `plan` or `apply` against AWS. Applying it would create billable
> resources: an EKS control plane, NAT gateways and EC2 nodes.

| Path | What it is |
|---|---|
| `modules/vpc` | 2–3 AZ VPC: private /20 and public /24 subnets per AZ, NAT per AZ (or one), S3 gateway endpoint, flow logs (KMS), default SG with no rules |
| `modules/eks` | EKS with a private endpoint, KMS-encrypted Secrets, all control plane logs, access entries, IMDSv2-only managed nodes, OIDC provider, core add-ons with IRSA |
| `modules/irsa` | An IAM role that one Kubernetes service account can assume (IRSA) |
| `modules/s3-bucket` | Private, versioned, TLS-only bucket with SSE-KMS (or SSE-S3), lifecycle, access logs, optional Object Lock |
| `envs/example` | The platform on AWS: VPC + EKS, `cdc-events` and `velero` buckets, IRSA roles for Kafka Connect, the CDC prober and Velero |

Design choices, version pins and the Checkov skips are explained in
[ADR 0016](../../docs/decisions/0016-aws-ready-iac.md).

## Check it locally (no AWS account needed)

```bash
make lint
```

Or check only the example stack:

```bash
cd terraform/aws/envs/example && terraform init -backend=false && terraform validate
```

```bash
tflint --init --config "$PWD/.tflint.hcl" && tflint --recursive --config "$PWD/.tflint.hcl"
```

Run the tflint command from the repo root. The absolute `--config` matters,
because in `--recursive` mode tflint otherwise ignores the config.

## If you did want to apply it

This is outside this repo's scope, and it costs money. You would need to:

1. Create a state bucket and pass it with
   `terraform init -backend-config=bucket=... -backend-config=key=... -backend-config=region=...`.
2. Set `cluster_admin_arns` (for example, your SSO admin role). Without it,
   nobody has cluster access, because the creator gets no implicit admin.
3. Reach the private API endpoint over a VPN or bastion, or set
   `api_public_access_cidrs` to your own IP range.
4. Check that `kubernetes_version` is on EKS standard support in your region.
