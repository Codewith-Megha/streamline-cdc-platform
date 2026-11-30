# Stack 2 of 2: Argo CD and the app-of-apps root Application.
#
# State lives in the in-cluster SeaweedFS S3 bucket created by ../cluster.
# Credentials come from AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY, which
# scripts/bootstrap.sh exports from the cluster stack's outputs.
terraform {
  required_version = ">= 1.9.0"

  backend "s3" {
    bucket = "terraform-state"
    key    = "local/bootstrap/terraform.tfstate"
    region = "us-east-1" # required by the backend; SeaweedFS ignores it

    endpoints = {
      s3 = "http://127.0.0.1:8333"
    }
    use_path_style = true # SeaweedFS serves buckets as paths, not subdomains

    # This is not AWS: skip the AWS-only account/region/STS checks.
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true

    # S3-native state locking (conditional writes); no DynamoDB needed.
    use_lockfile = true
  }

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
  }
}
