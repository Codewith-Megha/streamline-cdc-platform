# IAM Roles for Service Accounts (IRSA): an IAM role that exactly one
# Kubernetes service account can assume, through the cluster's OIDC provider.
# Pods get short-lived credentials for that role; no access keys exist anywhere.
#
# The workload's ServiceAccount is annotated with the role ARN:
#   eks.amazonaws.com/role-arn: <output role_arn>

locals {
  # The issuer without its scheme, as IAM condition keys use it.
  issuer = trimprefix(var.oidc_issuer_url, "https://")
}

resource "aws_iam_role" "this" {
  name                 = var.name
  description          = "IRSA role for ${var.namespace}/${var.service_account}"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  max_session_duration = 3600

  tags = var.tags
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    # Only this service account in this namespace...
    condition {
      test     = "StringEquals"
      variable = "${local.issuer}:sub"
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account}"]
    }

    # ...and only tokens minted for STS.
    condition {
      test     = "StringEquals"
      variable = "${local.issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# The role's own permissions, as a JSON policy document (least privilege,
# written next to the workload that needs it).
resource "aws_iam_role_policy" "inline" {
  count = var.policy_json == null ? 0 : 1

  name   = "${var.name}-permissions"
  role   = aws_iam_role.this.id
  policy = var.policy_json
}

# AWS managed policies, for the add-ons that document one (e.g. the EBS CSI driver).
resource "aws_iam_role_policy_attachment" "managed" {
  for_each = toset(var.managed_policy_arns)

  role       = aws_iam_role.this.name
  policy_arn = each.value
}
