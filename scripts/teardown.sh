#!/usr/bin/env bash
# `make down`: delete the cluster and everything in it.
# The bootstrap stack's state lives in the in-cluster bucket, so it goes with
# the cluster; only the cluster stack has state to destroy.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if [ -f "${CLUSTER_DIR}/terraform.tfstate" ]; then
  log "Destroying terraform/local/cluster"
  terraform -chdir="${CLUSTER_DIR}" init -input=false >/dev/null
  terraform -chdir="${CLUSTER_DIR}" destroy -input=false -auto-approve
fi

# Belt and braces: remove the kind cluster even if Terraform state was lost.
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  log "Deleting leftover kind cluster ${CLUSTER_NAME}"
  kind delete cluster --name "${CLUSTER_NAME}"
fi
log "Cluster ${CLUSTER_NAME} is gone"
