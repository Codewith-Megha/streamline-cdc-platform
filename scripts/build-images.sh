#!/usr/bin/env bash
# Builds the platform's own images and loads them into the kind cluster.
# Until Phase 3 publishes signed images to GHCR, they are built locally, under
# the same names they will have on GHCR, so no manifest changes are needed later.
# Idempotent: Docker reuses cached layers, and kind skips images already on a node.
#
# Optional: EXTRA_CA_BUNDLE=/path/to/ca.pem for networks with a TLS-intercepting proxy.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# name|build context — keep tags in sync with gitops/workloads.
IMAGES=(
  "ghcr.io/codewith-megha/streamline-orders-api:0.1.0|apps/orders-api"
  "ghcr.io/codewith-megha/streamline-kafka-connect:0.1.0|images/kafka-connect"
)

secret_args=()
if [ -n "${EXTRA_CA_BUNDLE:-}" ]; then
  [ -f "${EXTRA_CA_BUNDLE}" ] || die "EXTRA_CA_BUNDLE=${EXTRA_CA_BUNDLE} does not exist"
  secret_args=(--secret "id=ca,src=${EXTRA_CA_BUNDLE}")
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

for entry in "${IMAGES[@]}"; do
  image="${entry%%|*}"
  context="${REPO_ROOT}/${entry#*|}"
  log "Building ${image}"
  DOCKER_BUILDKIT=1 docker build "${secret_args[@]}" -t "${image}" "${context}"

  if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
    log "Loading ${image} into kind cluster ${CLUSTER_NAME}"
    # `docker save` + image-archive works with both the classic and the
    # containerd image store (plain `kind load docker-image` can fail on the latter).
    archive="${tmp_dir}/image.tar"
    docker save -o "${archive}" "${image}"
    kind load image-archive --name "${CLUSTER_NAME}" "${archive}"
    rm -f "${archive}"
  fi
done
