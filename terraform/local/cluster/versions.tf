# Stack 1 of 2: the kind cluster and the in-cluster S3 object store (SeaweedFS).
#
# This stack keeps LOCAL state on purpose: it creates the object store that every
# later stack uses as its S3 state backend, so it cannot keep its own state there
# (deleting the cluster would delete the state that describes it).
# See docs/decisions/0003-terraform-state-layout.md.
terraform {
  required_version = ">= 1.9.0"

  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "0.13.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}
