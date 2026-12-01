#!/usr/bin/env bash
# `make images`: builds the platform's own images locally and scans them with
# Trivy using the same gates as CI, for a fast check before pushing.
#
# The cluster never runs these local builds: it pulls the images that the
# ci-app workflow built, scanned and signed, and Kyverno rejects any
# ghcr.io/codewith-megha/* image without a valid signature from that CI.
#
# Optional: EXTRA_CA_BUNDLE=/path/to/ca.pem for networks with a TLS-intercepting proxy.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# name|build context|severities that fail the scan (same gates as ci-app.yml)
IMAGES=(
  "local/streamline-orders-api:dev|apps/orders-api|HIGH,CRITICAL"
  "local/streamline-kafka-connect:dev|images/kafka-connect|CRITICAL"
)

secret_args=()
if [ -n "${EXTRA_CA_BUNDLE:-}" ]; then
  [ -f "${EXTRA_CA_BUNDLE}" ] || die "EXTRA_CA_BUNDLE=${EXTRA_CA_BUNDLE} does not exist"
  secret_args=(--secret "id=ca,src=${EXTRA_CA_BUNDLE}")
fi

for entry in "${IMAGES[@]}"; do
  IFS='|' read -r image context severity <<<"${entry}"
  context="${REPO_ROOT}/${context}"
  log "Building ${image}"
  DOCKER_BUILDKIT=1 docker build "${secret_args[@]}" -t "${image}" "${context}"

  if command -v trivy >/dev/null; then
    log "Scanning ${image} (fails on: ${severity})"
    trivy image --quiet --scanners vuln --ignore-unfixed --ignorefile "${REPO_ROOT}/.trivyignore.yaml" \
      --severity "${severity}" --exit-code 1 "${image}"
  else
    warn "trivy not installed: skipping the scan"
  fi
done
