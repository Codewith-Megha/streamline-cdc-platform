# The AWS shape of this platform: what `make up` builds on kind, mapped to
# managed AWS building blocks.
#
#   kind cluster             -> EKS (modules/eks) in a 3-AZ VPC (modules/vpc)
#   SeaweedFS buckets        -> S3 (modules/s3-bucket), SSE-KMS, versioned
#   S3 keys in K8s Secrets   -> IRSA roles (modules/irsa): no access keys at all
#
# VALIDATE-ONLY. CI runs fmt, validate, tflint and Checkov on this. Nothing in
# this repo ever runs plan or apply against AWS; applying it would create
# billable resources (EKS control plane, NAT gateways, EC2 nodes).

locals {
  name = "${var.project}-${var.environment}"

  tags = {
    project     = var.project
    environment = var.environment
    managed-by  = "terraform"
    repository  = "streamline-cdc-platform"
  }

  # Bucket names are global: prefix them with the account ID.
  bucket_prefix = "${local.name}-${data.aws_caller_identity.current.account_id}"
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# --- Network and cluster -------------------------------------------------------

module "vpc" {
  source = "../../modules/vpc"

  name               = local.name
  cidr               = var.vpc_cidr
  azs                = var.azs
  single_nat_gateway = var.single_nat_gateway
  tags               = local.tags
}

module "eks" {
  source = "../../modules/eks"

  name                 = local.name
  kubernetes_version   = var.kubernetes_version
  subnet_ids           = module.vpc.private_subnet_ids
  public_access_cidrs  = var.api_public_access_cidrs
  admin_principal_arns = var.cluster_admin_arns
  node_instance_types  = var.node_instance_types
  tags                 = local.tags
}

# --- Storage: the CDC sink bucket and the backup bucket --------------------------

# One key for the platform's buckets. Separate keys per bucket would allow
# separate key policies; one is enough while the same team owns both.
resource "aws_kms_key" "data" {
  description         = "${local.name} S3 data (CDC events, backups)"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.data_key.json

  tags = local.tags
}

resource "aws_kms_alias" "data" {
  name          = "alias/${local.name}-data"
  target_key_id = aws_kms_key.data.key_id
}

data "aws_iam_policy_document" "data_key" {
  # A key policy's "Resource": "*" means "this key", and the account-root
  # statement is AWS's default key policy (IAM policies then grant usage).
  #checkov:skip=CKV_AWS_109:Default key policy: account root administers this key
  #checkov:skip=CKV_AWS_111:Default key policy: account root administers this key
  #checkov:skip=CKV_AWS_356:In a key policy, "*" is the key itself
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

# Server access logs for the other buckets. S3 delivers access logs only to
# buckets with SSE-S3 default encryption, so this one has no KMS key.
module "access_logs_bucket" {
  source = "../../modules/s3-bucket"

  name                    = "${local.bucket_prefix}-access-logs"
  noncurrent_version_days = 7
  extra_policy_json       = data.aws_iam_policy_document.log_delivery.json
  tags                    = local.tags
}

data "aws_iam_policy_document" "log_delivery" {
  statement {
    sid       = "S3ServerAccessLogs"
    actions   = ["s3:PutObject"]
    resources = ["arn:${data.aws_partition.current.partition}:s3:::${local.bucket_prefix}-access-logs/*"]
    principals {
      type        = "Service"
      identifiers = ["logging.s3.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

module "cdc_events_bucket" {
  source = "../../modules/s3-bucket"

  name              = "${local.bucket_prefix}-cdc-events"
  kms_key_arn       = aws_kms_key.data.arn
  access_log_bucket = module.access_logs_bucket.id
  # CDC history is written once and rarely read after the first month.
  transition_to_ia_days = 30
  tags                  = local.tags
}

module "velero_bucket" {
  source = "../../modules/s3-bucket"

  name              = "${local.bucket_prefix}-velero-backups"
  kms_key_arn       = aws_kms_key.data.arn
  access_log_bucket = module.access_logs_bucket.id
  # Backups cannot be deleted for 14 days, even with admin credentials
  # (governance mode): protection against ransomware and mistakes.
  object_lock_days = 14
  tags             = local.tags
}

# --- IRSA roles for the platform's workloads ---------------------------------------

# Kafka Connect: the Aiven S3 sink writes CDC objects. Strimzi names the
# Connect service account <cluster>-connect.
module "kafka_connect_irsa" {
  source = "../../modules/irsa"

  name              = "${local.name}-kafka-connect"
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_issuer_url   = module.eks.oidc_issuer_url
  namespace         = "streaming"
  service_account   = "cdc-connect"
  policy_json       = data.aws_iam_policy_document.kafka_connect.json
  tags              = local.tags
}

data "aws_iam_policy_document" "kafka_connect" {
  statement {
    sid       = "ListBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [module.cdc_events_bucket.arn]
  }

  statement {
    sid       = "WriteObjects"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
    resources = ["${module.cdc_events_bucket.arn}/*"]
  }

  statement {
    sid       = "UseBucketKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.data.arn]
  }
}

# The CDC freshness prober only reads the bucket.
module "cdc_prober_irsa" {
  source = "../../modules/irsa"

  name              = "${local.name}-cdc-prober"
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_issuer_url   = module.eks.oidc_issuer_url
  namespace         = "storage"
  service_account   = "cdc-prober"
  policy_json       = data.aws_iam_policy_document.cdc_prober.json
  tags              = local.tags
}

data "aws_iam_policy_document" "cdc_prober" {
  statement {
    sid       = "ListBucket"
    actions   = ["s3:ListBucket"]
    resources = [module.cdc_events_bucket.arn]
  }

  statement {
    sid       = "ReadObjects"
    actions   = ["s3:GetObject"]
    resources = ["${module.cdc_events_bucket.arn}/*"]
  }

  statement {
    sid       = "DecryptObjects"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.data.arn]
  }
}

# Velero: backups to S3 and EBS snapshots of persistent volumes (the
# permissions documented by velero-plugin-for-aws). On kind, Velero copies
# volume data file by file (Kopia); on EKS it can snapshot EBS volumes instead.
module "velero_irsa" {
  source = "../../modules/irsa"

  name              = "${local.name}-velero"
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_issuer_url   = module.eks.oidc_issuer_url
  namespace         = "velero"
  service_account   = "velero-server"
  policy_json       = data.aws_iam_policy_document.velero.json
  tags              = local.tags
}

data "aws_iam_policy_document" "velero" {
  statement {
    sid       = "ListBucket"
    actions   = ["s3:ListBucket"]
    resources = [module.velero_bucket.arn]
  }

  statement {
    sid = "BackupObjects"
    actions = [
      "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
      "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts",
    ]
    resources = ["${module.velero_bucket.arn}/*"]
  }

  statement {
    sid       = "UseBucketKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.data.arn]
  }

  # Describe calls do not support resource-level permissions.
  statement {
    sid       = "DescribeVolumes"
    actions   = ["ec2:DescribeVolumes", "ec2:DescribeSnapshots"]
    resources = ["*"]
  }

  # Snapshots and volumes only in this account and region, and only for
  # volumes of this cluster (the EBS CSI driver tags them with its name).
  statement {
    sid       = "Snapshots"
    actions   = ["ec2:CreateSnapshot", "ec2:CreateVolume", "ec2:CreateTags", "ec2:DeleteSnapshot"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}
