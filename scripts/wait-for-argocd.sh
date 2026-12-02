#!/usr/bin/env bash
# Waits until every Argo CD Application is Synced and Healthy.
# Exits non-zero (and prints the offenders) after TIMEOUT seconds.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Kafka (3 nodes) and Kafka Connect take a few minutes on a cold start.
TIMEOUT="${TIMEOUT:-900}"
# Done when the root app and every Application it created are Synced and
# Healthy. The root app's health already waits for its children (custom
# health check in terraform/local/bootstrap/values/argocd.yaml), so this works
# for any profile without listing apps here.

k() { kubectl --context "${KUBE_CONTEXT}" -n argocd "$@"; }

app_status() {
  k get applications.argoproj.io -o \
    jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.sync.status}{" "}{.status.health.status}{"\n"}{end}'
}

log "Waiting up to ${TIMEOUT}s for the Argo CD applications to be Synced and Healthy"
deadline=$(( $(date +%s) + TIMEOUT ))
while :; do
  status="$(app_status 2>/dev/null || true)"
  ok=1
  grep -qx "root Synced Healthy" <<<"${status}" || ok=0
  # Every app that exists must be Synced/Healthy, and there must be children.
  if [ -z "${status}" ] || grep -vq ' Synced Healthy$' <<<"${status}" || [ "$(wc -l <<<"${status}")" -lt 2 ]; then ok=0; fi

  if [ "${ok}" -eq 1 ]; then
    echo "${status}" | awk '{ printf "  %-18s %-10s %s\n", $1, $2, $3 }'
    log "All Argo CD applications are Synced and Healthy"
    exit 0
  fi
  if [ "$(date +%s)" -ge "${deadline}" ]; then
    echo "${status}" | awk '{ printf "  %-18s %-10s %s\n", $1, $2, $3 }' >&2
    k get applications.argoproj.io -o \
      jsonpath='{range .items[*]}{.metadata.name}{": "}{.status.conditions[*].message}{"\n"}{end}' >&2 || true
    die "timed out waiting for Argo CD"
  fi
  sleep 5
done
