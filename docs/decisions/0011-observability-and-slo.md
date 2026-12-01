# 0011 — Observability: kube-prometheus-stack and a black-box freshness SLO

- **Status:** Accepted
- **Date:** 2026-12-01

## Context
The platform's promise is that a change in Postgres shows up in object storage
quickly. The brief sets the SLO as "99% of changes land in object storage within
60 s", with Prometheus recording rules, burn-rate alerts, dashboards as code, and
a runbook linked from every alert. The whole stack must fit next to Kafka and
Postgres in about 10 GB of RAM.

## Decision

**Stack.** kube-prometheus-stack 94.3.0 (OCI chart) as an Argo CD app, trimmed:
- no etcd, scheduler, controller-manager, kube-proxy or API server scraping
  (kind does not expose most of them, and API server histograms are the most
  expensive series);
- 30 s scrape interval, 4-day retention on a 5 Gi volume;
- limits on every container;
- no admission-webhook job.

Everything we add lives in `observability/`: PodMonitors, PrometheusRules,
Grafana dashboards (JSON) and Alertmanager receivers. It is synced as one Argo
CD app.

**SLI: black-box, end to end (`cdc-prober`).**
- The prober creates a real order through orders-api every 15 s. It records
  the time until that order's change event is readable in `s3://cdc-events`.
- It is the same code path users depend on: API → Postgres WAL → Debezium →
  Kafka → S3 sink → SeaweedFS.
- Probes never seen within 300 s are counted as **timeouts**. Missing data is
  bad data, never "no data".
- good = histogram bucket `le="60.0"`; total = seen + timed out.
- Per-hop signals were rejected as the SLI:
  - Debezium `MilliSecondsBehindSource` covers only the first hop.
  - Consumer-group lag counts records, not seconds.
  - Neither sees the sink's 10 s commit interval or S3 being down.

**Alerting.** These follow the multi-window, multi-burn-rate approach from the
Google SRE Workbook:

| Burn rate | Windows | Severity |
|---|---|---|
| 14.4× | 1h and 5m | page |
| 6× | 6h and 30m | page |
| 3× | 1d and 2h | ticket |
| 1× | 3d and 6h | ticket |

- They are all one alert, `CDCFreshnessErrorBudgetBurn`, with `severity` and
  `window` labels, so they share one runbook.
- `CDCProberDown` catches an unmeasured SLO.
- Seven cause-level alerts say *where* the pipeline broke: connector failed,
  Debezium lag, sink lag, under-replicated partitions, Postgres down,
  replication-slot WAL, API 5xx.
- Every alert has a `runbook_url` pointing to `docs/runbooks/<alert>.md`.

**Rules are tested.**
- `promtool check rules` runs in `make lint` and CI.
- `promtool test rules` replays a synthetic outage: 60 healthy minutes, then all
  probes time out. It asserts that the fast-burn page fires (and nothing else),
  and that `CDCProberDown` fires when the prober disappears.

**Notifications are optional and secret-free in git.**
- `AlertmanagerConfig` receivers for Discord and Slack reference Secrets created
  by `make alerts-discord` / `make alerts-slack`.
- Without the Secret, the receiver is skipped and alerts stay visible in the
  Alertmanager and Grafana UIs.

**Canary analysis uses metrics.**
- orders-api metrics carry the Argo Rollouts pod-template hash.
- The canary analysis checks the canary's own 5xx ratio in Prometheus next to
  the readiness smoke test.

## Consequences
- **+** The SLI measures what consumers experience. Any broken hop, including
  "S3 is down", shows up in one number.
- **+** The rules are unit-tested, so a typo in a recording rule cannot
  silently disable paging.
- **−** Probe latency is measured until *detection* (polling every 2 s), so it
  can overstate the true value by up to 2 s. That errs on the safe side.
- **−** One probe every 15 s is 240 events per hour. That's enough for the
  1-hour windows. Short windows on a quiet system are noisier than with real
  traffic.
- **−** A 4-day retention means the error budget is computed over 3 days, not
  the usual 28–30. A long-term store (Thanos/Mimir) would fix that in production.
- **−** Monitoring costs about 1.5 GiB of RAM. The 8 GB lite profile (Phase 5)
  will make it optional.
