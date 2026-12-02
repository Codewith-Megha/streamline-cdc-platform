#!/usr/bin/env bash
# `make scale-demo`: shows KEDA scaling orders-consumer on Kafka lag.
#   1. Starts a time-boxed burst of orders (a Job running the load generator
#      at BURST_RATE orders/s for BURST_SECONDS), on top of the normal ~2/s.
#   2. Prints a timeline of consumer-group lag (as KEDA sees it) and replicas
#      while the consumer scales out (max 3: one per partition), drains the
#      backlog, and scales back in after the cooldown.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BURST_RATE="${BURST_RATE:-40}"
BURST_SECONDS="${BURST_SECONDS:-180}"
TIMEOUT="${TIMEOUT:-900}"
k() { kubectl --context "${KUBE_CONTEXT}" -n orders "$@"; }

k get scaledobject orders-consumer >/dev/null 2>&1 || die "ScaledObject orders/orders-consumer not found (is Phase 5 deployed?)"

# Same signed image (tag@digest) as orders-api, so Kyverno admits the Job.
image="$(k get rollout orders-api -o jsonpath='{.spec.template.spec.containers[0].image}')"
job="orders-burst-$(date +%s)"

log "Burst: ${BURST_RATE} orders/s for ${BURST_SECONDS}s (job ${job})"
k apply -f - >/dev/null <<YAML
apiVersion: batch/v1
kind: Job
metadata:
  name: ${job}
  labels:
    app.kubernetes.io/name: orders-burst
    app.kubernetes.io/part-of: streamline-cdc-platform
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 600
  activeDeadlineSeconds: $(( BURST_SECONDS + 120 ))
  template:
    metadata:
      labels:
        app.kubernetes.io/name: orders-burst
    spec:
      restartPolicy: Never
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        seccompProfile: { type: RuntimeDefault }
      containers:
        - name: loadgen
          image: ${image}
          command: ["python", "-m", "orders_api.loadgen"]
          env:
            - { name: ORDERS_API_URL, value: "http://orders-api:8080" }
            - { name: ORDERS_PER_SECOND, value: "${BURST_RATE}" }
            - { name: DURATION_SECONDS, value: "${BURST_SECONDS}" }
          resources:
            requests: { cpu: 100m, memory: 48Mi }
            limits: { cpu: 500m, memory: 96Mi }
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: [ALL] }
YAML

# KEDA's HPA exposes the lag it scales on (average per replica) and the
# replica counts; no Prometheus needed, so this also works in the lite profile.
hpa="keda-hpa-orders-consumer"
start=$(date +%s)
printf '\n  %-7s %-12s %-10s %s\n' "time" "lag/replica" "replicas" "burst job"
last="" max_replicas=0 first_scale_up="" back_to_min=""
while :; do
  now=$(( $(date +%s) - start ))
  lag="$(k get hpa "${hpa}" -o jsonpath='{.status.currentMetrics[0].external.current.averageValue}' 2>/dev/null || true)"
  replicas="$(k get deploy orders-consumer -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
  replicas="${replicas:-0}"
  # Count-based: on recent Kubernetes the first Job condition is
  # SuccessCriteriaMet, not Complete, so don't rely on condition order.
  succeeded="$(k get job "${job}" -o jsonpath='{.status.succeeded}' 2>/dev/null || true)"
  failed="$(k get job "${job}" -o jsonpath='{.status.failed}' 2>/dev/null || true)"
  if [ "${succeeded:-0}" -ge 1 ]; then phase="done"
  elif [ "${failed:-0}" -ge 1 ]; then phase="failed"
  else phase="running"; fi
  line="${lag:-?} ${replicas} ${phase}"
  if [ "${line}" != "${last}" ]; then
    printf '  %-7s %-12s %-10s %s\n' "+${now}s" "${lag:-?}" "${replicas}" "${phase}"
    last="${line}"
  fi
  [ "${replicas}" -gt "${max_replicas}" ] && max_replicas="${replicas}"
  [ -z "${first_scale_up}" ] && [ "${replicas}" -gt 1 ] && first_scale_up="${now}"
  if [ "${phase}" != running ] && [ "${max_replicas}" -gt 1 ] && [ "${replicas}" -le 1 ]; then
    back_to_min="${now}"; break
  fi
  [ "${now}" -ge "${TIMEOUT}" ] && break
  sleep 5
done

sent="$(k logs "job/${job}" 2>/dev/null | sed -n 's/.*done: \([0-9]*\) orders.*/\1/p' | tail -n1)"
echo
log "Summary"
echo "  burst orders sent:       ${sent:-?} in ${BURST_SECONDS}s (plus ~2/s background load)"
echo "  max replicas:            ${max_replicas}"
echo "  first scale-out after:   ${first_scale_up:-never} s"
echo "  back to 1 replica after: ${back_to_min:-not within ${TIMEOUT}s} s (burst lasted ${BURST_SECONDS}s)"
[ "${max_replicas}" -gt 1 ] || die "the consumer never scaled out; check: kubectl -n orders describe scaledobject orders-consumer"
