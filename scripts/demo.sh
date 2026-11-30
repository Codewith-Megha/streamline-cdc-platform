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

export_s3_credentials
S3="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_endpoint)"

s3() { # s3 <path+query>: signed GET against SeaweedFS
  curl -fsS --aws-sigv4 "aws:amz:us-east-1:s3" \
    --user "${AWS_ACCESS_KEY_ID}:${AWS_SECRET_ACCESS_KEY}" "${S3}/$1"
}

# All object keys under one prefix, following ListObjectsV2 pagination.
list_keys() {
  local prefix="$1" token="" page
  while :; do
    page="$(s3 "${BUCKET}?list-type=2&prefix=$(printf '%s' "${prefix}" | sed 's/=/%3D/g; s#/#%2F#g')${token:+&continuation-token=${token}}")"
    grep -o '<Key>[^<]*</Key>' <<<"${page}" | sed 's/<[^>]*>//g' || true
    grep -q '<IsTruncated>true</IsTruncated>' <<<"${page}" || break
    token="$(grep -o '<NextContinuationToken>[^<]*' <<<"${page}" | sed 's/.*>//' | jq -sRr @uri)"
  done
}

# Objects are laid out as <topic>/dt=YYYY-MM-DD/hr=HH/... (UTC), so only the
# current hour (and the next one, if the hour rolls over) has to be scanned.
# GNU date uses -d @epoch, BSD/macOS date uses -r epoch.
hour_prefix() {
  date -u -d "@$1" "+${TOPIC}/dt=%Y-%m-%d/hr=%H/" 2>/dev/null || date -u -r "$1" "+${TOPIC}/dt=%Y-%m-%d/hr=%H/"
}
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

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
      # Percent-encode "=" (from dt=/hr=) so curl's SigV4 signature matches the server's.
      if line="$(s3 "${BUCKET}/${key//=/%3D}" | gzip -dc | grep -F "\"${customer}\"" | head -n1)" && [ -n "${line}" ]; then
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
