#!/usr/bin/env bash
# Validates the PrometheusRule files in observability/rules with promtool and
# runs the rule unit tests in observability/rules/tests. promtool comes from
# the pinned Prometheus image, so only Docker is needed.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PROMETHEUS_IMAGE="quay.io/prometheus/prometheus:v3.16.0-distroless"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# A PrometheusRule's .spec is exactly a Prometheus rule file ({groups: [...]}).
for f in "${REPO_ROOT}"/observability/rules/*.yaml; do
  python3 -c 'import sys, yaml; yaml.safe_dump(yaml.safe_load(open(sys.argv[1]))["spec"], open(sys.argv[2], "w"))' \
    "${f}" "${work}/$(basename "${f}")"
done
cp "${REPO_ROOT}"/observability/rules/tests/*.yaml "${work}/"
chmod -R a+rX "${work}"

rule_files=() test_files=()
for f in "${work}"/*.yaml; do
  case "${f}" in
    *.test.yaml) test_files+=("$(basename "${f}")") ;;
    *) rule_files+=("$(basename "${f}")") ;;
  esac
done

run_promtool() { docker run --rm --entrypoint promtool -v "${work}:/rules:ro" -w /rules "${PROMETHEUS_IMAGE}" "$@"; }
log "promtool check rules"
run_promtool check rules "${rule_files[@]}"
log "promtool test rules"
run_promtool test rules "${test_files[@]}"
