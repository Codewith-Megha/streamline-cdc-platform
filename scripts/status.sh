#!/usr/bin/env bash
# Prints a quick health overview of the platform.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}" || die "kind cluster '${CLUSTER_NAME}' does not exist (run: make up)"

log "Nodes"
kubectl --context "${KUBE_CONTEXT}" get nodes -o wide
log "Argo CD applications"
kubectl --context "${KUBE_CONTEXT}" -n argocd get applications.argoproj.io
log "Pods not Running/Completed"
kubectl --context "${KUBE_CONTEXT}" get pods -A --field-selector=status.phase!=Running,status.phase!=Succeeded
log "Object store"
curl -fsS -o /dev/null -w '  S3 /healthz -> HTTP %{http_code}\n' http://127.0.0.1:8333/healthz
