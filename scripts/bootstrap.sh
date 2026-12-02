#!/usr/bin/env bash
# `make up`: create the kind cluster + object store, then Argo CD + app-of-apps,
# then wait until Argo CD reports every Application Synced and Healthy.
# Safe to re-run: every step is a Terraform apply or a read-only wait.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Argo CD pulls manifests from the remote git repo, not from this checkout.
# Default to the current branch so feature branches can be tested end to end.
GITOPS_REVISION="${GITOPS_REVISION:-$(git -C "${REPO_ROOT}" rev-parse --abbrev-ref HEAD)}"
# full (default) or lite (8 GB laptops); see README "Lite profile".
PROFILE="${PROFILE:-full}"
case "${PROFILE}" in full|lite) ;; *) die "PROFILE must be full or lite (got '${PROFILE}')" ;; esac

# The lite profile runs kind with one worker instead of two (each node costs
# ~0.6 GiB of overhead). An explicit TF_VAR_worker_count still wins.
if [ "${PROFILE}" = lite ]; then
  export TF_VAR_worker_count="${TF_VAR_worker_count:-1}"
fi
want_nodes=$(( ${TF_VAR_worker_count:-2} + 1 ))
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  have_nodes="$(kind get nodes --name "${CLUSTER_NAME}" | wc -l)"
  if [ "${have_nodes}" -ne "${want_nodes}" ]; then
    die "cluster ${CLUSTER_NAME} has ${have_nodes} nodes but profile ${PROFILE} needs ${want_nodes}: run 'make down' first"
  fi
fi
if [ "${GITOPS_REVISION}" = "HEAD" ]; then
  die "detached HEAD: set GITOPS_REVISION to a branch, tag or commit that exists on the remote."
fi

if upstream="$(git -C "${REPO_ROOT}" rev-parse --verify --quiet '@{u}')"; then
  if [ "$(git -C "${REPO_ROOT}" rev-parse HEAD)" != "${upstream}" ]; then
    warn "local branch differs from its upstream: Argo CD will sync what is pushed, not your local commits."
  fi
else
  warn "branch '${GITOPS_REVISION}' has no upstream: push it, or Argo CD cannot find the revision."
fi
if [ -n "$(git -C "${REPO_ROOT}" status --porcelain -- gitops)" ]; then
  warn "uncommitted changes under gitops/ will not be seen by Argo CD."
fi

log "Stack 1/2: kind cluster + SeaweedFS object store (terraform/local/cluster)"
terraform -chdir="${CLUSTER_DIR}" init -input=false -upgrade=false >/dev/null
terraform -chdir="${CLUSTER_DIR}" apply -input=false -auto-approve

export_s3_credentials
s3_endpoint="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_endpoint)"

log "Waiting for the S3 endpoint ${s3_endpoint}"
for _ in $(seq 1 60); do
  if curl -fsS -o /dev/null "${s3_endpoint}/healthz"; then break; fi
  sleep 2
done
curl -fsS -o /dev/null "${s3_endpoint}/healthz" || die "S3 endpoint did not become ready"

log "Stack 2/2: Argo CD + root app (terraform/local/bootstrap, state in S3), tracking '${GITOPS_REVISION}', profile ${PROFILE}"
# -reconfigure: the backend's bucket is recreated whenever the cluster is, so
# never try to migrate state from a previous cluster's backend.
# The backend endpoint is passed here so a non-default S3 host port works.
terraform -chdir="${BOOTSTRAP_DIR}" init -input=false -reconfigure \
  -backend-config="endpoints={s3=\"${s3_endpoint}\"}" >/dev/null
terraform -chdir="${BOOTSTRAP_DIR}" apply -input=false -auto-approve \
  -var "kube_context=${KUBE_CONTEXT}" \
  -var "gitops_revision=${GITOPS_REVISION}" \
  -var "profile=${PROFILE}"

"${REPO_ROOT}/scripts/wait-for-argocd.sh"

cat <<MSG

$(log "Platform is up")
  kubectl context : ${KUBE_CONTEXT}
  Argo CD UI      : http://127.0.0.1:8080  (user: admin, password: make argocd-password)
  S3 endpoint     : ${s3_endpoint}  (credentials: make s3-credentials)
  orders-api      : http://127.0.0.1:8081/docs

  Next: make demo   (insert an order, wait for it to land in the S3 bucket)
MSG
