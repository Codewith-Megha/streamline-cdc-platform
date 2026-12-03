#!/usr/bin/env python3
"""Turn the raw data of one chaos run (scripts/chaos-run.sh) into a Markdown report.

Inputs in --work:
  probes.tsv   customer  sent_ms  http_code  api_seconds    (one probe order per line)
  landed.tsv   customer  s3_last_modified_epoch             (one line per object holding it)
  samples.tsv  epoch_ms  pods_ready  pods_total  restarts  firing_alerts

Freshness of a probe = LastModified of the first S3 object that holds it minus
the time the order was sent. LastModified has 1 s resolution.
"""
import argparse
import statistics
import time
from pathlib import Path

SLO_SECONDS = 60


def read_tsv(path: Path) -> list[list[str]]:
    if not path.exists():
        return []
    return [line.split("\t") for line in path.read_text().splitlines() if line.strip()]


def fmt_s(v: float | None) -> str:
    return "n/a" if v is None else f"{v:.1f} s"


def hypothesis(file: Path) -> str:
    lines = []
    for line in file.read_text().splitlines():
        if not line.startswith("#"):
            break
        text = line.lstrip("#").strip()
        if text.startswith("Run:"):
            continue
        lines.append(text)
    return " ".join(lines).strip()


def main() -> None:
    p = argparse.ArgumentParser()
    for name in ("work", "experiment", "file", "run-id", "kind", "selector", "commit", "profile"):
        p.add_argument(f"--{name}", required=True)
    for name in ("start-ms", "inject-ms", "remove-ms"):
        p.add_argument(f"--{name}", type=int, required=True)
    a = p.parse_args()
    work = Path(a.work)
    t0 = a.inject_ms / 1000

    landed: dict[str, float] = {}
    for customer, modified in read_tsv(work / "landed.tsv"):
        landed[customer] = min(float(modified), landed.get(customer, float("inf")))

    probes = []  # (offset from T0, customer, http code, api seconds, freshness or None)
    for customer, sent_ms, code, api_s in sorted(read_tsv(work / "probes.tsv"), key=lambda r: int(r[1])):
        sent = int(sent_ms) / 1000
        fresh = None
        if customer in landed:
            fresh = max(0.0, landed[customer] - sent)  # clamp the 1 s LastModified rounding
        probes.append((sent - t0, customer, code, float(api_s), fresh))

    ok = [x for x in probes if x[2].startswith("2")]
    failed = [x for x in probes if not x[2].startswith("2")]
    lost = [x for x in ok if x[4] is None]
    before = [x[4] for x in ok if x[0] < 0 and x[4] is not None]
    after = [x for x in ok if x[0] >= 0]
    after_fresh = [x[4] for x in after if x[4] is not None]
    base_p50 = statistics.median(before) if before else None
    base_max = max(before) if before else None

    # "Recovered": from this probe on, every probe is back within the baseline
    # band (baseline max + 5 s), and none was lost.
    threshold = (base_max or 0) + 5
    degraded = [x for x in after if x[4] is None or x[4] > threshold]
    if not degraded:
        recovery = "no degradation beyond the baseline band"
    else:
        last_bad = max(x[0] for x in degraded)
        later = [x for x in after if x[0] > last_bad]
        recovery = f"+{later[0][0]:.0f} s after injection" if later else "not within the run"

    # Pods and alerts from the samples.
    samples = []
    for row in read_tsv(work / "samples.tsv"):
        ms, ready, total, restarts, alerts = (row + ["", "", "", "", ""])[:5]
        samples.append((int(ms) / 1000 - t0, ready, total, restarts, alerts))
    pre = [s for s in samples if s[0] < 0]
    post = [s for s in samples if s[0] >= 0]
    not_ready = [s for s in post if s[1] != s[2]]
    pods_line = "all ready throughout"
    if not_ready:
        first_bad = not_ready[0][0]
        back = [s for s in post if s[0] > not_ready[-1][0] and s[1] == s[2]]
        pods_line = f"first not ready +{first_bad:.0f} s, all ready again " + (
            f"+{back[0][0]:.0f} s" if back else "not within the run")
    restarts = "n/a"
    try:
        restarts = str(int(post[-1][3]) - int(pre[-1][3] if pre else post[0][3]))
    except (IndexError, ValueError):
        pass

    def alert_names(s):
        return set() if s[4] in ("", "-", "n/a", "?") else set(s[4].split(","))
    baseline_alerts = set().union(*(alert_names(s) for s in pre)) if pre else set()
    new_alerts: dict[str, list[float]] = {}
    for s in post:
        for name in alert_names(s) - baseline_alerts:
            new_alerts.setdefault(name, []).append(s[0])
    if samples and all(s[4] == "n/a" for s in samples):
        alerts_line = "n/a (no Prometheus in this profile)"
    elif new_alerts:
        alerts_line = ", ".join(f"`{n}` +{v[0]:.0f}..+{v[-1]:.0f} s" for n, v in sorted(new_alerts.items(), key=lambda kv: kv[1][0]))
    else:
        alerts_line = "none"

    max_after = max(after_fresh) if after_fresh else None
    over_slo = sum(1 for f in after_fresh if f > SLO_SECONDS)
    run_date = time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(a.start_ms / 1000))

    out = []
    out.append(f"# Chaos run: {a.experiment}\n")
    out.append(f"- Run `{a.run_id}`, {run_date}, commit `{a.commit}`, profile `{a.profile}`")
    out.append(f"- Fault: `{a.kind}` on `{a.selector}` (chaos/{a.experiment}.yaml), injected at T0, "
               f"removed at T0+{(a.remove_ms - a.inject_ms) / 1000:.0f} s; baseline started at "
               f"T0{(a.start_ms - a.inject_ms) / 1000:.0f} s")
    out.append(f"- Experiment: {hypothesis(Path(a.file))}\n")
    out.append("## Summary\n")
    out.append("| Measure | Value |")
    out.append("|---|---|")
    out.append(f"| Probe orders sent | {len(probes)} ({len(ok)} accepted by the API, {len(failed)} failed) |")
    out.append(f"| Accepted probes lost (never reached S3) | {len(lost)} |")
    out.append(f"| Freshness before the fault (p50 / max) | {fmt_s(base_p50)} / {fmt_s(base_max)} |")
    out.append(f"| Freshness after T0 (max) | {fmt_s(max_after)} |")
    out.append(f"| Probes over the {SLO_SECONDS} s SLO threshold | {over_slo} of {len(after)} sent after T0 |")
    out.append(f"| Back within the baseline band (max + 5 s) | {recovery} |")
    out.append(f"| Target pods | {pods_line}; {restarts} container restart(s) |")
    out.append(f"| Alerts that started firing | {alerts_line} |")
    if baseline_alerts:
        out.append(f"| Alerts already firing before T0 | {', '.join(sorted(baseline_alerts))} |")
    api_max = max((x[3] for x in probes), default=0.0)
    out.append(f"| orders-api: slowest probe request | {api_max:.2f} s |")
    out.append("")
    out.append("## Timeline\n")
    out.append("Offsets are from T0 (fault injected). Freshness = probe order sent through the API until "
               "the S3 object holding its change event was written (1 s resolution).\n")
    out.append("| Sent | API | API time | Freshness |")
    out.append("|---:|---|---:|---:|")
    for off, _customer, code, api_s, fresh in probes:
        f = "lost" if (fresh is None and code.startswith("2")) else ("-" if fresh is None else f"{fresh:.0f} s")
        out.append(f"| {off:+.0f} s | {code} | {api_s:.2f} s | {f} |")
    out.append("")
    out.append("Pod and alert samples (every 5 s; only changes are listed):\n")
    out.append("| Sample | Target pods ready | Restarts | Firing alerts |")
    out.append("|---:|---|---:|---|")
    previous = None
    for off, ready, total, rs, alerts in samples:
        if (ready, total, rs, alerts) != previous:
            out.append(f"| {off:+.0f} s | {ready}/{total} | {rs} | {alerts} |")
            previous = (ready, total, rs, alerts)
    print("\n".join(out))


if __name__ == "__main__":
    main()
