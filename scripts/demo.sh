#!/usr/bin/env bash
# `make demo`: proves the CDC path end to end and times it.
#   1. Create an order through orders-api (-> INSERT into Postgres).
#   2. Poll the S3 bucket until an object containing that order appears
#      (Postgres WAL -> Debezium -> Kafka -> S3 sink -> SeaweedFS).
#   3. Print the end-to-end latency and the change event as stored in S3.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

API="${ORDERS_API_URL:-http://127.0.0.1:8081}"
BUCKET="cdc-events"
TOPIC="cdc.public.orders"
TIMEOUT="${TIMEOUT:-180}"

s3_init
list_keys() { s3_list "${BUCKET}" "$1" | cut -f1; }
hour_prefix() { cdc_hour_prefix "${TOPIC}" "$1"; }

command -v jq >/dev/null || die "jq is required for make demo (e.g. sudo apt-get install -y jq)"
command -v python3 >/dev/null || die "python3 is required for make demo"
curl -fsS -o /dev/null "${API}/readyz" || die "orders-api is not ready at ${API} (is the platform up? try: make status)"

customer="demo-$(date +%s)-${RANDOM}"
start_epoch="$(date +%s)"
before="$(list_keys "$(hour_prefix "${start_epoch}")")"

log "Creating order for customer ${customer}"
start_ms="$(now_ms)"
order="$(curl -fsS -X POST "${API}/orders" -H 'Content-Type: application/json' \
  -d "{\"customer_id\": \"${customer}\", \"amount_cents\": 4200, \"currency\": \"EUR\"}")"
order_id="$(jq -r .id <<<"${order}")"
echo "  ${order}"

log "Waiting up to ${TIMEOUT}s for order ${order_id} to land in s3://${BUCKET}/${TOPIC}/"
declare -A checked=()
while read -r k; do [ -n "${k}" ] && checked["${k}"]=1; done <<<"${before}"

deadline=$(( start_epoch + TIMEOUT ))
while [ "$(date +%s)" -lt "${deadline}" ]; do
  now="$(date +%s)"
  for prefix in $(printf '%s\n' "$(hour_prefix "${start_epoch}")" "$(hour_prefix "${now}")" | sort -u); do
    while read -r key; do
      [ -z "${key}" ] && continue
      [ -n "${checked[${key}]:-}" ] && continue
      checked["${key}"]=1
      if line="$(s3_get "${BUCKET}/${key}" | gzip -dc | grep -F "\"${customer}\"" | head -n1)" && [ -n "${line}" ]; then
        elapsed_ms=$(( $(now_ms) - start_ms ))
        log "Found in s3://${BUCKET}/${key}"
        jq . <<<"${line}"
        printf '\n\033[1;32mEnd-to-end latency (API insert -> object visible in S3): %d.%03d s\033[0m\n' \
          $(( elapsed_ms / 1000 )) $(( elapsed_ms % 1000 ))
        exit 0
      fi
    done < <(list_keys "${prefix}")
  done
  sleep 2
done
die "order ${order_id} did not appear in S3 within ${TIMEOUT}s. Check: kubectl -n streaming get kafkaconnectors"
