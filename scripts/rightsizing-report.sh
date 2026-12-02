#!/usr/bin/env bash
# `make rightsizing`: VPA recommendations (from Goldilocks and the VPAs in
# gitops/platform/rightsizing) next to the requests/limits currently set.
# VPA runs in recommendation-only mode; applying advice is a reviewed git change.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v jq >/dev/null || die "jq is required"
kubectl --context "${KUBE_CONTEXT}" get vpa -A -o json | jq -r '
  def cpu: if . == null then "-" else tostring end;
  ["NAMESPACE/VPA", "CONTAINER", "TARGET cpu", "TARGET mem", "RANGE cpu", "RANGE mem"],
  (.items[]
   | (.metadata.namespace + "/" + .metadata.name) as $n
   | (.status.recommendation.containerRecommendations // [])[]
   | [$n, .containerName, (.target.cpu|cpu), (.target.memory|cpu),
      ((.lowerBound.cpu|cpu) + ".." + (.upperBound.cpu|cpu)),
      ((.lowerBound.memory|cpu) + ".." + (.upperBound.memory|cpu))])
  | @tsv' | awk -F'\t' '{ printf "%-32s %-22s %-11s %-11s %-14s %s\n", $1, $2, $3, $4, $5, $6 }'
echo
echo "Memory values are bytes; e.g. 104857600 = 100Mi. Recommendations need a few"
echo "minutes of data at first, and get more confident over hours/days of real load."
