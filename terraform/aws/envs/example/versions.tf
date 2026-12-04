# Validate-only root module: see main.tf.
terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.74.0"
    }
  }

  # Remote state in S3 with native locking (no DynamoDB table needed since
  # Terraform 1.10). Settings come from a file at init time, e.g.
  #   terraform init -backend-config=backend.hcl
  # CI runs `terraform init -backend=false`, so no bucket or credentials are needed.
  backend "s3" {}
}

provider "aws" {
  region = var.region

  # Every resource gets these tags (cost allocation, ownership).
  default_tags {
    tags = {
      project     = var.project
      environment = var.environment
      managed-by  = "terraform"
    }
  }
}
