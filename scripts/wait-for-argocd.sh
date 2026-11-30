#!/usr/bin/env bash
# Waits until every Argo CD Application is Synced and Healthy.
# Exits non-zero (and prints the offenders) after TIMEOUT seconds.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Kafka (3 nodes) and Kafka Connect take a few minutes on a cold start.
TIMEOUT="${TIMEOUT:-900}"
# Applications the app-of-apps must have produced before we call it done:
# the root plus every `- name:` entry under `apps:` in gitops/bootstrap/values.yaml.
mapfile -t EXPECTED_APPS < <(
  echo root
  sed -n 's/^  - name: \([a-z0-9-]*\).*/\1/p' "${REPO_ROOT}/gitops/bootstrap/values.yaml"
)

k() { kubectl --context "${KUBE_CONTEXT}" -n argocd "$@"; }

app_status() {
  k get applications.argoproj.io -o \
    jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.sync.status}{" "}{.status.health.status}{"\n"}{end}'
}

log "Waiting up to ${TIMEOUT}s for ${#EXPECTED_APPS[@]} Argo CD applications to be Synced and Healthy"
deadline=$(( $(date +%s) + TIMEOUT ))
while :; do
  status="$(app_status 2>/dev/null || true)"
  ok=1
  for app in "${EXPECTED_APPS[@]}"; do
    grep -qx "${app} Synced Healthy" <<<"${status}" || ok=0
  done
  # Any app that exists must also be Synced/Healthy, not just the expected ones.
  if [ -n "${status}" ] && grep -vq ' Synced Healthy$' <<<"${status}"; then ok=0; fi

  if [ "${ok}" -eq 1 ]; then
    echo "${status}" | awk '{ printf "  %-12s %-10s %s\n", $1, $2, $3 }'
    log "All Argo CD applications are Synced and Healthy"
    exit 0
  fi
  if [ "$(date +%s)" -ge "${deadline}" ]; then
    echo "${status}" | awk '{ printf "  %-12s %-10s %s\n", $1, $2, $3 }' >&2
    k get applications.argoproj.io -o \
      jsonpath='{range .items[*]}{.metadata.name}{": "}{.status.conditions[*].message}{"\n"}{end}' >&2 || true
    die "timed out waiting for Argo CD"
  fi
  sleep 5
done
