#!/usr/bin/env bash
# Stores a Discord or Slack incoming-webhook URL as a Kubernetes Secret for
# Alertmanager and enables that receiver (observability/alerting/receivers.yaml).
# The URL never touches git.
# Usage: scripts/set-alert-webhook.sh discord|slack   (reads WEBHOOK_URL, or
# prompts without echoing it).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kind="${1:-}"
case "${kind}" in
  discord|slack) ;;
  *) die "usage: $0 discord|slack" ;;
esac

url="${WEBHOOK_URL:-}"
if [ -z "${url}" ]; then
  read -r -s -p "Paste the ${kind} webhook URL (input hidden): " url
  echo
fi
case "${url}" in
  https://*) ;;
  *) die "the webhook URL must start with https://" ;;
esac

# Read from a file descriptor so the URL is not visible in the process list,
# and use printf so no trailing newline ends up in the secret.
kubectl --context "${KUBE_CONTEXT}" -n monitoring create secret generic "alertmanager-${kind}" \
  --from-file=webhook-url=<(printf '%s' "${url}") --dry-run=client -o yaml \
  | kubectl --context "${KUBE_CONTEXT}" apply -f - >/dev/null
# Switch the receiver on (observability/alerting/receivers.yaml). Argo CD does
# not manage this label, so it is kept across syncs.
kubectl --context "${KUBE_CONTEXT}" -n monitoring label alertmanagerconfig "${kind}" \
  alerting.streamline.dev/enabled=true --overwrite >/dev/null
log "Saved secret monitoring/alertmanager-${kind} and enabled the ${kind} receiver. Alertmanager picks it up within a minute."
