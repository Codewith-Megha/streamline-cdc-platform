#!/usr/bin/env bash
# `make dr-test`: disaster-recovery drill for the `orders` namespace (orders-api,
# load generator, consumer and the orders-db Postgres cluster with its volume).
#
#   1. Pause Argo CD auto-sync for the apps that own `orders`, so Argo CD does
#      not recreate an empty database before Velero restores the real one.
#   2. Consistent backup: fence orders-db (Postgres stops cleanly, the pod and
#      volume stay), Velero backs up the namespace with its volume data (Kopia
#      file-system backup to SeaweedFS), unfence.
#   3. Keep writing for DISASTER_AFTER seconds (these orders will be lost:
#      that is the RPO), then delete the whole namespace.
#   4. Restore from the backup, unfence, wait for Postgres and orders-api.
#      Verify that every order that existed before the backup is back.
#   5. Resume Argo CD auto-sync and check that CDC still reaches S3.
#
# RTO is measured from the start of the restore until orders-api serves
# requests on the restored data; the time from deletion is reported too.
# Writes a report to docs/dr/<UTC time>-dr-test.md.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

NS="orders"
DB_CLUSTER="orders-db"
API="${ORDERS_API_URL:-http://127.0.0.1:8081}"
DISASTER_AFTER="${DISASTER_AFTER:-30}"
TIMEOUT="${TIMEOUT:-600}"
# Argo CD apps that create resources in the orders namespace. The root app
# goes first: it would otherwise switch auto-sync back on for its children.
APPS=(root namespaces postgres orders-api rightsizing)
k() { kubectl --context "${KUBE_CONTEXT}" "$@"; }
for tool in jq python3 curl; do command -v "${tool}" >/dev/null || die "${tool} is required"; done

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP="dr-${STAMP,,}"
REPORT="${REPO_ROOT}/docs/dr/${STAMP}-dr-test.md"
WORK="$(mktemp -d)"
declare -A T=() # event name -> epoch ms
mark() { T["$1"]="$(now_ms)"; } # mark <event>: remember when it happened
secs() { awk -v a="${T[$1]}" -v b="${T[$2]}" 'BEGIN { printf "%.1f", (b - a) / 1000 }'; }

wait_for() { # wait_for <description> <timeout s> <command...>
  local what="$1" timeout="$2" deadline; shift 2
  deadline=$(( $(date +%s) + timeout ))
  until "$@" >/dev/null 2>&1; do
    [ "$(date +%s)" -lt "${deadline}" ] || die "timed out after ${timeout}s waiting for ${what}"
    sleep 2
  done
}

sql() { # sql <query>: runs on the Postgres primary as the superuser (local socket)
  k -n "${NS}" exec "${DB_CLUSTER}-1" -c postgres -- psql -d orders -tAqc "$1"
}

# Fully qualified: CloudNativePG also has a "Backup" kind.
velero_phase() { k -n velero get "$1.velero.io" "$2" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
wait_velero() { # wait_velero <backups|restores> <name>: until Completed
  local phase deadline=$(( $(date +%s) + TIMEOUT ))
  while :; do
    phase="$(velero_phase "$1" "$2")"
    case "${phase}" in
      Completed) return 0 ;;
      Failed | PartiallyFailed | FailedValidation | FinalizingPartiallyFailed)
        k -n velero get "$1.velero.io" "$2" -o yaml >&2
        [ "$1" = backups ] && k -n velero get podvolumebackups.velero.io -l "velero.io/backup-name=$2" \
          -o custom-columns=VOLUME:.spec.volume,PHASE:.status.phase,MESSAGE:.status.message >&2
        die "velero $1 $2 ended in phase ${phase}" ;;
    esac
    [ "$(date +%s)" -lt "${deadline}" ] || die "timed out waiting for velero $1 $2 (phase: ${phase:-none})"
    sleep 2
  done
}

db_fenced() { k -n "${NS}" get clusters.postgresql.cnpg.io "${DB_CLUSTER}" -o jsonpath='{.metadata.annotations.cnpg\.io/fencedInstances}' 2>/dev/null; }
fence()   { k -n "${NS}" annotate clusters.postgresql.cnpg.io "${DB_CLUSTER}" --overwrite 'cnpg.io/fencedInstances=["*"]' >/dev/null; }
unfence() { k -n "${NS}" annotate clusters.postgresql.cnpg.io "${DB_CLUSTER}" 'cnpg.io/fencedInstances-' >/dev/null; }
pod_ready()     { [ "$(k -n "${NS}" get pod "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "$2" ]; }
db_accepts()    { sql 'SELECT 1' | grep -qx 1; }
api_ready()     { curl -fsS -o /dev/null --max-time 3 "${API}/readyz"; }
api_writes()    { curl -fsS -o /dev/null --max-time 5 -X POST "${API}/orders" -H 'Content-Type: application/json' \
                    -d '{"customer_id": "dr-drill", "amount_cents": 1, "currency": "EUR"}'; }
ns_gone()       { ! k get namespace "${NS}" >/dev/null 2>&1; }

# --- preflight ---------------------------------------------------------------
k -n velero get backupstoragelocation default >/dev/null 2>&1 \
  || die "Velero is not installed (it is part of the full profile, not lite)"
[ "$(k -n velero get backupstoragelocation default -o jsonpath='{.status.phase}')" = "Available" ] \
  || die "Velero backup location 'default' is not Available: kubectl -n velero describe bsl default"
unhealthy="$(k -n argocd get applications -o json \
  | jq -r '.items[] | select(.status.sync.status != "Synced" or .status.health.status != "Healthy") | .metadata.name')"
[ -z "${unhealthy}" ] || [ "${FORCE:-0}" = 1 ] \
  || die "not every Argo CD app is Synced/Healthy (${unhealthy//$'\n'/, }); fix that first or set FORCE=1"
api_ready || die "orders-api is not ready at ${API}"
[ -z "$(db_fenced)" ] || die "${DB_CLUSTER} is already fenced: unfence it first (kubectl -n ${NS} annotate cluster ${DB_CLUSTER} cnpg.io/fencedInstances-)"

# --- 1. pause Argo CD auto-sync (restored on exit, whatever happens) ----------
for app in "${APPS[@]}"; do
  k -n argocd get application "${app}" -o json | jq -c '.spec.syncPolicy' > "${WORK}/${app}.syncPolicy.json"
done
resume_argocd() {
  local i app
  # Root last: re-enabling it re-renders the children with their auto-sync on.
  for (( i = ${#APPS[@]} - 1; i >= 0; i-- )); do
    app="${APPS[i]}"
    [ -s "${WORK}/${app}.syncPolicy.json" ] || continue
    k -n argocd patch application "${app}" --type merge \
      -p "{\"spec\":{\"syncPolicy\":$(cat "${WORK}/${app}.syncPolicy.json")}}" >/dev/null || warn "could not resume auto-sync of ${app}"
  done
}
# If the drill stops half way, never leave Postgres fenced (writes down).
cleanup() {
  if [ -n "$(db_fenced)" ]; then warn "unfencing ${DB_CLUSTER}"; unfence || true; fi
  resume_argocd
}
trap cleanup EXIT
for app in "${APPS[@]}"; do
  k -n argocd patch application "${app}" --type json -p '[{"op":"remove","path":"/spec/syncPolicy/automated"}]' >/dev/null
done
log "Argo CD auto-sync paused for: ${APPS[*]}"

# --- 2. consistent backup -----------------------------------------------------
read -r pre_count pre_max < <(sql 'SELECT count(*), coalesce(max(id), 0) FROM orders' | tr '|' ' ')
log "Before the backup: ${pre_count} orders (max id ${pre_max})"
mark fence_start; log "Fencing ${DB_CLUSTER}: Postgres shuts down cleanly so its files are consistent"
fence
wait_for "Postgres to stop" 120 pod_ready "${DB_CLUSTER}-1" False
mark backup_start; log "Velero backup ${BACKUP} (namespace ${NS}, volume data via Kopia)"
k apply -f - >/dev/null <<EOF
apiVersion: velero.io/v1
kind: Backup
metadata:
  name: ${BACKUP}
  namespace: velero
  labels:
    app.kubernetes.io/part-of: streamline-cdc-platform
spec:
  includedNamespaces: [${NS}]
  # Volume data is opt-in: gitops/platform/postgres/cluster.yaml annotates the
  # Postgres pods with backup.velero.io/backup-volumes=pgdata.
  defaultVolumesToFsBackup: false
  storageLocation: default
  ttl: 72h0m0s
EOF
wait_velero backups "${BACKUP}"
mark backup_done; log "Backup completed in $(secs backup_start backup_done)s; unfencing"
unfence
wait_for "Postgres to accept connections again" 180 db_accepts
mark unfenced; log "Postgres is back after $(secs fence_start unfenced)s of write downtime"
backup_items="$(k -n velero get backups.velero.io "${BACKUP}" -o jsonpath='{.status.progress.itemsBackedUp}')"
# Velero only *warns* when it cannot back up a volume (e.g. a hostPath PV)
# and still reports the backup as Completed. Check the database volume.
backup_bytes="$(k -n velero get podvolumebackups.velero.io -l "velero.io/backup-name=${BACKUP}" -o json \
  | jq '[.items[] | select(.spec.volume == "pgdata" and .status.phase == "Completed") | .status.progress.totalBytes // 0] | add // 0')"
[ "${backup_bytes}" -gt 0 ] \
  || die "backup ${BACKUP} does not contain the Postgres data volume (pgdata); see: kubectl -n velero get podvolumebackups"
log "Backup holds ${backup_items} objects and ${backup_bytes} bytes of Postgres data"

# --- 3. disaster --------------------------------------------------------------
log "Writing for another ${DISASTER_AFTER}s (lost in the drill: the RPO)"
sleep "${DISASTER_AFTER}"
read -r dis_count dis_max < <(sql 'SELECT count(*), coalesce(max(id), 0) FROM orders' | tr '|' ' ')
mark disaster; log "DISASTER: deleting namespace ${NS} (${dis_count} orders, max id ${dis_max})"
k delete namespace "${NS}" --wait=false >/dev/null
deadline=$(( $(date +%s) + TIMEOUT )); next_report=$(( $(date +%s) + 30 ))
until ns_gone; do
  [ "$(date +%s)" -lt "${deadline}" ] || die "timed out waiting for namespace ${NS} to be deleted"
  if [ "$(date +%s)" -ge "${next_report}" ]; then # what is the deletion waiting for?
    log "  still deleting: $(k -n "${NS}" get pods,clusters.postgresql.cnpg.io,rollouts,scaledobjects,pvc \
      --no-headers -o custom-columns=KIND:.kind,NAME:.metadata.name 2>/dev/null | awk '{ printf "%s/%s ", $1, $2 }')"
    next_report=$(( $(date +%s) + 30 ))
  fi
  sleep 2
done
mark deleted; log "Namespace ${NS} is gone after $(secs disaster deleted)s"
api_ready && die "orders-api still answers after the namespace was deleted?"

# --- 4. restore -----------------------------------------------------------------
mark restore_start; log "Restoring ${NS} from ${BACKUP}"
k apply -f - >/dev/null <<EOF
apiVersion: velero.io/v1
kind: Restore
metadata:
  name: ${BACKUP}
  namespace: velero
  labels:
    app.kubernetes.io/part-of: streamline-cdc-platform
spec:
  backupName: ${BACKUP}
  # KEDA recreates its HPA from the ScaledObject; a restored copy would make
  # KEDA's webhook reject the ScaledObject (found by the second drill run).
  excludedResources: [horizontalpodautoscalers.autoscaling]
  # Velero adds an init container to the restored Postgres pod that copies
  # the volume data back before Postgres starts.
  restorePVs: true
EOF
wait_velero restores "${BACKUP}"
mark restore_done; log "Velero restore completed in $(secs restore_start restore_done)s"
# The backup was taken while fenced, so the restored cluster is fenced too:
# Postgres only starts once we say so, after its data is in place.
unfence
wait_for "Postgres to accept connections" "${TIMEOUT}" db_accepts
mark db_ready; log "Postgres is up on the restored volume"
wait_for "orders-api to be ready" "${TIMEOUT}" api_ready
wait_for "orders-api to accept writes" 120 api_writes
mark api_ready; log "orders-api serves reads and writes again: RTO $(secs restore_start api_ready)s"

read -r post_count _ < <(sql 'SELECT count(*), coalesce(max(id), 0) FROM orders' | tr '|' ' ')
kept="$(sql "SELECT count(*) FROM orders WHERE id <= ${pre_max}")"
[ "${kept}" = "${pre_count}" ] \
  || die "data check failed: ${kept} of the ${pre_count} orders from before the backup were restored"
lost=$(( dis_max - pre_max ))
log "Data check passed: all ${pre_count} orders from before the backup are back"

# --- 5. resume GitOps and check CDC -------------------------------------------
resume_argocd
trap - EXIT
log "Argo CD auto-sync resumed; waiting for every app to be Synced/Healthy"
wait_for "Argo CD apps to be Synced/Healthy" "${TIMEOUT}" bash -c \
  "[ -z \"\$(kubectl --context ${KUBE_CONTEXT} -n argocd get applications -o json | jq -r '.items[] | select(.status.sync.status != \"Synced\" or .status.health.status != \"Healthy\") | .metadata.name')\" ]"
mark gitops_ok; log "Argo CD: all apps Synced/Healthy"
cdc_out="$("${REPO_ROOT}/scripts/demo.sh" 2>&1)" || { echo "${cdc_out}" >&2; die "CDC did not reach S3 after the restore"; }
cdc_latency="$(grep -o 'latency.*: [0-9.]* s' <<<"${cdc_out}" | grep -o '[0-9.]* s$')"
mark cdc_ok; log "CDC to S3 works after the restore (${cdc_latency})"

# --- report -------------------------------------------------------------------
mkdir -p "$(dirname "${REPORT}")"
cat > "${REPORT}" <<EOF
# DR drill: ${NS} namespace

- Run ${STAMP}, commit \`$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo unknown)\`, Velero backup \`${BACKUP}\`
- Scenario: the whole \`${NS}\` namespace (orders-api, consumer, load generator,
  the \`${DB_CLUSTER}\` Postgres cluster and its volume) is deleted ${DISASTER_AFTER} s
  after a backup, while the load generator keeps writing.

| Measure | Value |
|---|---|
| Write downtime to take a consistent backup (fence, back up, unfence) | $(secs fence_start unfenced) s |
| Velero backup duration | $(secs backup_start backup_done) s (${backup_items} items, ${backup_bytes} bytes of volume data) |
| Velero restore duration (objects + volume data) | $(secs restore_start restore_done) s |
| **RTO**: restore started -> orders-api serving the restored data | **$(secs restore_start api_ready) s** |
| Time from deletion -> orders-api serving again | $(secs disaster api_ready) s (includes $(secs disaster deleted) s for the namespace to be deleted) |
| Orders before the backup / restored / check | ${pre_count} / ${post_count} / all ${pre_count} restored |
| **RPO**: orders written after the backup, lost | **${lost}** (max id ${dis_max} at deletion, ${pre_max} in the backup); RPO = time since the last backup |
| Argo CD back to Synced/Healthy after resuming auto-sync | $(secs api_ready gitops_ok) s |
| CDC check after the restore (insert -> S3) | ${cdc_latency} |
EOF
log "Report: ${REPORT#"${REPO_ROOT}"/}"
cat "${REPORT}"
