#!/usr/bin/env bash
# Checks the tools `make up` needs and reports available memory.
# Exits non-zero if a required tool is missing or Docker is not running.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

missing=0

# version_ge A B -> true if A >= B (dotted versions).
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]; }

check() { # name min_version actual_version
  local name="$1" min="$2" actual="$3"
  if [ -z "${actual}" ]; then
    printf '  %-10s MISSING (need >= %s)\n' "${name}" "${min}"; missing=1
  elif version_ge "${actual}" "${min}"; then
    printf '  %-10s %-10s ok\n' "${name}" "${actual}"
  else
    printf '  %-10s %-10s too old (need >= %s)\n' "${name}" "${actual}" "${min}"; missing=1
  fi
}

ver() { grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1; }

log "Required tools"
check docker    24.0   "$(docker version --format '{{.Client.Version}}' 2>/dev/null | ver || true)"
check kind      0.33.0 "$(kind version 2>/dev/null | ver || true)"
check kubectl   1.35.0 "$(kubectl version --client 2>/dev/null | ver || true)"
check terraform 1.9.0  "$(terraform version 2>/dev/null | ver || true)"
check git       2.30   "$(git --version 2>/dev/null | ver || true)"
check curl      7.0    "$(curl --version 2>/dev/null | ver || true)"
check make      3.81   "$(make --version 2>/dev/null | ver || true)"
check bash      4.4    "${BASH_VERSION%%(*}"   # macOS ships 3.2: brew install bash
check jq        1.6    "$(jq --version 2>/dev/null | ver || true)"
check python3   3.9    "$(python3 --version 2>/dev/null | ver || true)"

log "Optional tools (used by 'make lint')"
for t in helm shellcheck; do
  if command -v "$t" >/dev/null 2>&1; then printf '  %-10s ok\n' "$t"; else printf '  %-10s not installed\n' "$t"; fi
done

log "Docker daemon"
if docker info >/dev/null 2>&1; then
  echo "  running (server $(docker version --format '{{.Server.Version}}'))"
  docker_mem_gib=$(( $(docker info --format '{{.MemTotal}}') / 1024 / 1024 / 1024 ))
  echo "  memory available to Docker: ~${docker_mem_gib} GiB"
  cgroup_version="$(docker info --format '{{.CgroupVersion}}' 2>/dev/null || echo unknown)"
  echo "  cgroup version: ${cgroup_version}"
  if [ "${cgroup_version}" = "1" ]; then
    warn "cgroup v1 host: Kubernetes >= 1.35 refuses to start on it by default. See README 'Troubleshooting'."
  fi
else
  echo "  NOT running"; missing=1
fi

log "Host memory"
case "$(uname -s)" in
  Linux)
    total_kib=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    avail_kib=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    awk -v t="${total_kib}" -v a="${avail_kib}" 'BEGIN { printf "  total %.1f GiB, available %.1f GiB\n", t/1048576, a/1048576 }'
    avail_gib=$(( avail_kib / 1024 / 1024 ))
    ;;
  Darwin)
    total_b=$(sysctl -n hw.memsize)
    page=$(sysctl -n hw.pagesize)
    free_pages=$(vm_stat | awk '/Pages (free|inactive|speculative)/ {gsub("\\.","",$NF); s+=$NF} END {print s}')
    awk -v t="${total_b}" -v f="${free_pages}" -v p="${page}" 'BEGIN { printf "  total %.1f GiB, available ~%.1f GiB\n", t/1073741824, f*p/1073741824 }'
    avail_gib=$(( free_pages * page / 1024 / 1024 / 1024 ))
    ;;
  *) avail_gib=0; echo "  unknown OS; check memory manually" ;;
esac
if [ "${avail_gib}" -lt 7 ]; then
  warn "less than 7 GiB available: use the lite profile (PROFILE=lite make up), which ran within 6 GiB."
elif [ "${avail_gib}" -lt 11 ] && [ "${PROFILE:-full}" = full ]; then
  warn "the full profile needs ~10 GiB; with less, use PROFILE=lite make up."
fi

# CPUs Docker can use (on Windows: what WSL2 is given in .wslconfig). The
# full profile ran fine on a 4-vCPU Linux VM, but on a WSL2 laptop with
# processors=4 (and swapping) its control plane fell behind: leader-election
# leases timed out and controllers restarted in a loop.
log "CPUs"
cpus="$(docker info --format '{{.NCPU}}' 2>/dev/null || echo 0)"
echo "  available to Docker: ${cpus}"
if [ "${cpus}" -gt 0 ] && [ "${cpus}" -lt 6 ] && [ "${PROFILE:-full}" = full ]; then
  warn "6+ CPUs recommended for the full profile (${cpus} available); on Windows raise processors= in .wslconfig (or remove it), or use PROFILE=lite."
fi

if [ "${missing}" -ne 0 ]; then
  die "prerequisites missing — see above. Install guides are linked in README.md."
fi
log "All prerequisites satisfied."
