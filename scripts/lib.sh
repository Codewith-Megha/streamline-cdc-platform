#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts.
set -euo pipefail

# Variables below are used by the scripts that source this file.
# shellcheck disable=SC2034
{
  REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  CLUSTER_DIR="${REPO_ROOT}/terraform/local/cluster"
  BOOTSTRAP_DIR="${REPO_ROOT}/terraform/local/bootstrap"
  CLUSTER_NAME="${CLUSTER_NAME:-streamline}"
  KUBE_CONTEXT="kind-${CLUSTER_NAME}"
}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Local endpoints must never go through an HTTP proxy, if one is configured.
export NO_PROXY="${NO_PROXY:+${NO_PROXY},}127.0.0.1,localhost"
export no_proxy="${NO_PROXY}"

# Export the S3 credentials of the in-cluster object store so the bootstrap
# stack's S3 backend (and the aws CLI, if you use it) can reach it.
export_s3_credentials() {
  AWS_ACCESS_KEY_ID="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_access_key_id)"
  AWS_SECRET_ACCESS_KEY="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_secret_access_key)"
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
}

# --- S3 helpers (SeaweedFS, signed with curl's built-in SigV4) ---------------
# s3_init: credentials + laptop endpoint. Then:
#   s3_get <bucket>/<key>           -> object body on stdout
#   s3_list <bucket> <prefix>       -> "<key>\t<last-modified epoch seconds>" per object
s3_init() {
  export_s3_credentials
  S3_ENDPOINT="$(terraform -chdir="${CLUSTER_DIR}" output -raw s3_endpoint)"
  export S3_ENDPOINT
}

s3_get() {
  # Percent-encode "=" in the key (from the dt=/hr= prefixes) so curl's SigV4
  # signature matches the server's; a "?query" part is passed through as is.
  local key="${1%%\?*}" query=""
  [[ "$1" == *\?* ]] && query="?${1#*\?}"
  local path="${key//=/%3D}${query}"
  curl -fsS --aws-sigv4 "aws:amz:us-east-1:s3" \
    --user "${AWS_ACCESS_KEY_ID}:${AWS_SECRET_ACCESS_KEY}" "${S3_ENDPOINT}/${path}"
}

s3_list() { # follows ListObjectsV2 pagination
  local bucket="$1" prefix token="" page
  prefix="$(printf '%s' "$2" | sed 's/=/%3D/g; s#/#%2F#g')"
  while :; do
    page="$(s3_get "${bucket}?list-type=2&prefix=${prefix}${token:+&continuation-token=${token}}")"
    python3 -I -c '
import sys, xml.etree.ElementTree as ET
from datetime import datetime
root = ET.fromstring(sys.stdin.read())
for c in root.iter():
    if c.tag.endswith("Contents"):
        f = {e.tag.split("}")[-1]: e.text for e in c}
        ts = datetime.fromisoformat(f["LastModified"].replace("Z", "+00:00")).timestamp()
        print(f["Key"] + "\t" + format(ts, ".3f"))
' <<<"${page}"
    grep -q '<IsTruncated>true</IsTruncated>' <<<"${page}" || break
    token="$(grep -o '<NextContinuationToken>[^<]*' <<<"${page}" | sed 's/.*>//' | jq -sRr @uri)"
  done
}

# Objects written by the S3 sink are laid out as <topic>/dt=YYYY-MM-DD/hr=HH/
# (UTC). Prints the prefix for an epoch timestamp (GNU or BSD date).
cdc_hour_prefix() { # cdc_hour_prefix <topic> <epoch>
  date -u -d "@$2" "+$1/dt=%Y-%m-%d/hr=%H/" 2>/dev/null || date -u -r "$2" "+$1/dt=%Y-%m-%d/hr=%H/"
}
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }
