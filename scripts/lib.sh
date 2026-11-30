#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts.
set -euo pipefail

# Variables below are used by the scripts that source this file.
# shellcheck disable=SC2034
{
  REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  CLUSTER_DIR="${REPO_ROOT}/terraform/local/cluster"
  BOOTSTRAP_DIR="${REPO_ROOT}/terraform/local/bootstrap"
  CLUSTER_NAME="${CLUSTER_NAME:-streamline}"
  KUBE_CONTEXT="kind-${CLUSTER_NAME}"
}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Local endpoints must never go through an HTTP proxy, if one is configured.
export NO_PROXY="${NO_PROXY:+${NO_PROXY},}127.0.0.1,localhost"
export no_proxy="${NO_PROXY}"

# Export the S3 credentials of the in-cluster object store so the bootstrap
# stack's S3 backend (and the aws CLI, if you use it) can reach it.
export_s3_credentials() {
  AWS_ACCESS_KEY_ID="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_access_key_id)"
  AWS_SECRET_ACCESS_KEY="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_secret_access_key)"
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
}
