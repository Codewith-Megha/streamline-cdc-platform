#!/usr/bin/env bash
# `make slo`: prints the CDC freshness SLI and probe latency percentiles, as
# measured by the cdc-prober and computed by Prometheus.
#   WINDOW=1h make slo     (default 1h; must be covered by the data collected so far)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

WINDOW="${WINDOW:-1h}"
PORT="${PROM_PORT:-19090}"

kubectl --context "${KUBE_CONTEXT}" -n monitoring port-forward svc/kps-prometheus "${PORT}:9090" >/dev/null 2>&1 &
pf=$!
trap 'kill ${pf} 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -fs -o /dev/null "http://127.0.0.1:${PORT}/-/ready" && break; sleep 1; done

q() { # q <promql> -> first value, or "n/a"
  curl -fsG "http://127.0.0.1:${PORT}/api/v1/query" --data-urlencode "query=$1" \
    | jq -r '.data.result[0].value[1] // "n/a"'
}
good="sum(increase(cdc_probe_latency_seconds_bucket{le=\"60.0\"}[${WINDOW}]))"
seen="sum(increase(cdc_probe_latency_seconds_count[${WINDOW}]))"
lost="(sum(increase(cdc_probe_timeouts_total[${WINDOW}])) or vector(0))"
pct() { awk -v v="$1" 'BEGIN { if (v == "n/a") print v; else printf "%.3f%%\n", v * 100 }'; }
sec() { awk -v v="$1" 'BEGIN { if (v == "n/a" || v == "NaN") print "n/a"; else printf "%.1f s\n", v }'; }

log "CDC freshness over the last ${WINDOW} (SLO: 99% of changes in S3 within 60 s)"
printf '  %-34s %s\n' "probes seen in S3:" "$(q "${seen}" | awk '{ printf "%.0f", $1 }')"
printf '  %-34s %s\n' "probes timed out (bad):" "$(q "${lost}" | awk '{ printf "%.0f", $1 }')"
printf '  %-34s %s\n' "SLI (within 60 s / all probes):" "$(pct "$(q "${good} / (${seen} + ${lost})")")"
for p in 0.50 0.95 0.99; do
  printf '  %-34s %s\n' "latency p${p#0.}:" \
    "$(sec "$(q "histogram_quantile(${p}, sum by (le) (rate(cdc_probe_latency_seconds_bucket[${WINDOW}])))")")"
done
printf '  %-34s %s\n' "error budget left (3d window):" "$(pct "$(q 'cdc_freshness:error_budget_remaining:ratio_3d')")"
echo "  (percentiles are interpolated within histogram buckets: 2.5/5/10/15/20/30/45/60 s ...)"
