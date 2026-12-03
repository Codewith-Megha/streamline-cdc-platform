#!/usr/bin/env bash
# `make chaos EXPERIMENT=<name>`: run one Chaos Mesh experiment from chaos/ and
# measure what it does to the CDC pipeline, end to end.
#
#   1. Preflight: Chaos Mesh installed, every Argo CD app Synced/Healthy.
#   2. Every PROBE_INTERVAL seconds, create a probe order through orders-api
#      (baseline first, then during and after the fault).
#   3. Every 5 s, sample the target pods (ready/restarts) and the firing alerts.
#   4. Inject the fault at T0, keep it for OBSERVE_SECONDS (or until the
#      experiment's own duration ends), then remove it.
#   5. Wait until every probe order has landed in the S3 bucket, and take the
#      landing time from the object's LastModified (1 s resolution).
#   6. Write a report to chaos/reports/<UTC time>-<experiment>.md.
#
#   make chaos EXPERIMENT=connect-worker-kill
#   OBSERVE_SECONDS=300 make chaos EXPERIMENT=kafka-broker-kill
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

EXPERIMENT="${EXPERIMENT:-${1:-}}"
BASELINE_SECONDS="${BASELINE_SECONDS:-60}"
OBSERVE_SECONDS="${OBSERVE_SECONDS:-240}" # fault active (pod-kill: one shot) + recovery
PROBE_INTERVAL="${PROBE_INTERVAL:-5}"
DRAIN_TIMEOUT="${DRAIN_TIMEOUT:-300}"     # after the window, for late probes to land
API="${ORDERS_API_URL:-http://127.0.0.1:8081}"
BUCKET="cdc-events"
TOPIC="cdc.public.orders"
PROM_PORT="${PROM_PORT:-19091}"
k() { kubectl --context "${KUBE_CONTEXT}" "$@"; }

experiments() { find "${REPO_ROOT}/chaos" -maxdepth 1 -name '*.yaml' -exec basename {} .yaml \; | sort; }
if [ -z "${EXPERIMENT}" ] || [ ! -f "${REPO_ROOT}/chaos/${EXPERIMENT}.yaml" ]; then
  echo "usage: make chaos EXPERIMENT=<name>   (one of: $(experiments | paste -sd' ' -))" >&2
  exit 2
fi
FILE="${REPO_ROOT}/chaos/${EXPERIMENT}.yaml"
for tool in jq python3 curl; do command -v "${tool}" >/dev/null || die "${tool} is required"; done

# --- preflight ---------------------------------------------------------------
k get crd podchaos.chaos-mesh.org >/dev/null 2>&1 \
  || die "Chaos Mesh is not installed (it is part of the full profile, not lite)"
read -r KIND NS NAME < <(k create --dry-run=client -f "${FILE}" -o jsonpath='{.kind} {.metadata.namespace} {.metadata.name}{"\n"}')
SELECTOR="$(k create --dry-run=client -f "${FILE}" -o json \
  | jq -r '.spec.selector.labelSelectors | to_entries | map("\(.key)=\(.value)") | join(",")')"
TARGET_NS="$(k create --dry-run=client -f "${FILE}" -o json | jq -r '.spec.selector.namespaces[0]')"

unhealthy="$(k -n argocd get applications -o json \
  | jq -r '.items[] | select(.status.sync.status != "Synced" or .status.health.status != "Healthy") | .metadata.name')"
[ -z "${unhealthy}" ] || [ "${FORCE:-0}" = 1 ] \
  || die "not every Argo CD app is Synced/Healthy (${unhealthy//$'\n'/, }); fix that first or set FORCE=1"
curl -fsS -o /dev/null "${API}/readyz" || die "orders-api is not ready at ${API}"

# A leftover experiment from an interrupted run would skew the baseline.
k delete -f "${FILE}" --ignore-not-found --wait=true >/dev/null

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
RUN_ID="chaos-${STAMP}"
WORK="$(mktemp -d)"
REPORT="${REPO_ROOT}/chaos/reports/${STAMP}-${EXPERIMENT}.md"
mkdir -p "$(dirname "${REPORT}")"

PROM=""
if k -n monitoring get svc kps-prometheus >/dev/null 2>&1; then
  k -n monitoring port-forward svc/kps-prometheus "${PROM_PORT}:9090" >/dev/null 2>&1 &
  PF_PID=$!
  for _ in $(seq 1 30); do curl -fs -o /dev/null "http://127.0.0.1:${PROM_PORT}/-/ready" && PROM=1 && break; sleep 1; done
fi

cleanup() {
  for pid in $(jobs -p); do kill "${pid}" 2>/dev/null || true; done
  k delete -f "${FILE}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  if [ -n "${PF_PID:-}" ]; then kill "${PF_PID}" 2>/dev/null || true; fi
}
trap cleanup EXIT

firing_alerts() { # comma-separated names of firing alerts, or "-"
  [ -n "${PROM}" ] || { echo "n/a"; return; }
  curl -fsG "http://127.0.0.1:${PROM_PORT}/api/v1/query" --data-urlencode 'query=ALERTS{alertstate="firing"}' 2>/dev/null \
    | jq -r '[.data.result[].metric.alertname] | unique | if length == 0 then "-" else join(",") end' 2>/dev/null || echo "?"
}

# --- background: probe orders and samples --------------------------------------
START_MS="$(now_ms)"
END_MS=$(( START_MS + (BASELINE_SECONDS + OBSERVE_SECONDS) * 1000 ))

probe_loop() {
  local i=0 sent_ms
  while [ "$(now_ms)" -lt "${END_MS}" ]; do
    i=$(( i + 1 ))
    sent_ms="$(now_ms)"
    # Each probe in the background, so a slow API does not delay the next one.
    ( out="$(curl -s -o /dev/null -w '%{http_code}\t%{time_total}' --max-time 15 -X POST "${API}/orders" \
        -H 'Content-Type: application/json' \
        -d "{\"customer_id\": \"${RUN_ID}-${i}\", \"amount_cents\": 100, \"currency\": \"EUR\"}")" || true
      printf '%s\t%s\t%s\n' "${RUN_ID}-${i}" "${sent_ms}" "${out:-000	0}" >> "${WORK}/probes.tsv" ) &
    sleep "${PROBE_INTERVAL}"
  done
  wait
}

sample_loop() {
  local pods
  while [ "$(now_ms)" -lt "${END_MS}" ]; do
    # ready/total and total restarts of the pods the experiment targets.
    pods="$(k -n "${TARGET_NS}" get pods -l "${SELECTOR}" -o json 2>/dev/null | jq -r '
      [.items[] | {ready: ([.status.conditions[]? | select(.type == "Ready" and .status == "True")] | length),
                   restarts: ([.status.containerStatuses[]?.restartCount] | add // 0)}]
      | "\(map(.ready) | add // 0)\t\(length)\t\(map(.restarts) | add // 0)"' || printf '?\t?\t?')"
    printf '%s\t%s\t%s\n' "$(now_ms)" "${pods}" "$(firing_alerts)" >> "${WORK}/samples.tsv"
    sleep 5
  done
}

log "Run ${RUN_ID}: ${KIND} ${NS}/${NAME} on pods ${SELECTOR}"
log "Baseline for ${BASELINE_SECONDS}s (a probe order every ${PROBE_INTERVAL}s)"
probe_loop & PROBE_PID=$!
sample_loop & SAMPLE_PID=$!
sleep "${BASELINE_SECONDS}"

# --- inject ------------------------------------------------------------------
log "Injecting ${EXPERIMENT}"
INJECT_MS="$(now_ms)"
k apply -f "${FILE}" >/dev/null
injected=""
for _ in $(seq 1 30); do
  injected="$(k -n "${NS}" get "${KIND,,}" "${NAME}" -o json \
    | jq -r '.status.conditions[]? | select(.type == "AllInjected") | .status')"
  [ "${injected}" = "True" ] && break
  sleep 2
done
if [ "${injected}" != "True" ]; then
  warn "Chaos Mesh could not inject the fault within 60s:"
  k -n "${NS}" get "${KIND,,}" "${NAME}" -o json \
    | jq -r '.status.experiment.containerRecords[]?.events[]? | "  \(.operation) \(.type): \(.message // "")"' | sort -u >&2 || true
  k -n "${NS}" get events --field-selector "involvedObject.name=${NAME}" 2>/dev/null | tail -5 >&2 || true
  if [ "${KIND}" = "NetworkChaos" ]; then
    warn "NetworkChaos uses tc netem: the Docker host kernel needs the sch_netem module (modprobe sch_netem)."
  fi
  # Chaos Mesh cannot "recover" a fault it never applied, so its finalizer
  # would keep the object forever. Nothing was injected, so it is safe to drop.
  k delete -f "${FILE}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  k -n "${NS}" patch "${KIND,,}" "${NAME}" --type merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1 || true
  die "experiment not injected; nothing was measured"
fi
log "Injected at +$(( (INJECT_MS - START_MS) / 1000 ))s; observing for ${OBSERVE_SECONDS}s"

wait "${SAMPLE_PID}" "${PROBE_PID}"
REMOVE_MS="$(now_ms)"
k delete -f "${FILE}" --ignore-not-found --wait=true >/dev/null
log "Fault removed. Waiting up to ${DRAIN_TIMEOUT}s for every probe order to land in s3://${BUCKET}"

# --- collect landing times from S3 ---------------------------------------------
s3_init
sent_ok="$(awk -F'\t' '$3 ~ /^2/' "${WORK}/probes.tsv" | wc -l | tr -d ' ')"
: > "${WORK}/landed.tsv"
declare -A seen=()
deadline=$(( $(date +%s) + DRAIN_TIMEOUT ))
while :; do
  start_s=$(( START_MS / 1000 ))
  for prefix in $(for t in "${start_s}" $(( start_s + 3600 )) "$(date +%s)"; do cdc_hour_prefix "${TOPIC}" "${t}"; done | sort -u); do
    while IFS=$'\t' read -r key modified; do
      [ -z "${key}" ] && continue
      [ -n "${seen[${key}]:-}" ] && continue
      # Only objects written since the run started can hold its probes.
      awk -v m="${modified}" -v s="${start_s}" 'BEGIN { exit !(m >= s - 5) }' || { seen["${key}"]=1; continue; }
      seen["${key}"]=1
      s3_get "${BUCKET}/${key}" | gzip -dc | grep -o "\"${RUN_ID}-[0-9]*\"" | tr -d '"' | sort -u \
        | awk -v m="${modified}" '{ print $0 "\t" m }' >> "${WORK}/landed.tsv" || true
    done < <(s3_list "${BUCKET}" "${prefix}")
  done
  landed="$(cut -f1 "${WORK}/landed.tsv" | sort -u | wc -l | tr -d ' ')"
  [ "${landed}" -ge "${sent_ok}" ] && break
  [ "$(date +%s)" -ge "${deadline}" ] && { warn "${landed}/${sent_ok} probe orders landed before the timeout"; break; }
  sleep 5
done

# --- report ------------------------------------------------------------------
python3 -I "${REPO_ROOT}/scripts/chaos-report.py" \
  --work "${WORK}" --experiment "${EXPERIMENT}" --file "${FILE}" --run-id "${RUN_ID}" \
  --start-ms "${START_MS}" --inject-ms "${INJECT_MS}" --remove-ms "${REMOVE_MS}" \
  --kind "${KIND}" --selector "${TARGET_NS}/${SELECTOR}" \
  --commit "$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo unknown)" \
  --profile "${PROFILE:-full}" > "${REPORT}"
log "Report: ${REPORT#"${REPO_ROOT}"/} (raw data: ${WORK})"
sed -n '/^## Summary/,/^## Timeline/p' "${REPORT}" | sed '$d'
