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
  # Memory comes as bytes ("104857600") or with a unit ("250Mi"); show Mi.
  def mem: if . == null then "-"
    elif test("^[0-9]+$") then ((tonumber / 1048576 | floor | tostring) + "Mi")
    else . end;
  ["NAMESPACE/VPA", "CONTAINER", "TARGET cpu", "TARGET mem", "RANGE cpu", "RANGE mem"],
  (.items[]
   | (.metadata.namespace + "/" + .metadata.name) as $n
   | (.status.recommendation.containerRecommendations // [])[]
   | [$n, .containerName, (.target.cpu|cpu), (.target.memory|mem),
      ((.lowerBound.cpu|cpu) + ".." + (.upperBound.cpu|cpu)),
      ((.lowerBound.memory|mem) + ".." + (.upperBound.memory|mem))])
  | @tsv' | awk -F'\t' '{ printf "%-32s %-22s %-11s %-11s %-14s %s\n", $1, $2, $3, $4, $5, $6 }'
echo
echo "TARGET is what VPA would request. RANGE is lower..upper bound; it narrows as"
echo "the recommender sees more data (minutes at first, hours/days to be confident)."
