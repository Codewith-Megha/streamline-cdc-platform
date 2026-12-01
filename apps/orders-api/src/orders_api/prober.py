"""CDC freshness prober: the SLI behind the replication-lag SLO.

Black-box and end to end. Every PROBE_INTERVAL seconds it creates an order
through orders-api, with customer_id "probe-<uuid>", then watches the S3 bucket
until that order's change event appears in an object written by the S3 sink.
The time from the API call to "visible in S3" is the probe's latency.

  cdc_probe_latency_seconds         histogram of successful probes
  cdc_probe_timeouts_total          probes not seen within PROBE_TIMEOUT (120 s; counted as bad)
  cdc_probe_sent_total              probes created
  cdc_probe_errors_total{stage}     API or S3 errors
  cdc_probe_pending                 probes in flight

SLO (observability/rules/slo-cdc-freshness.yaml): 99% of changes visible in S3
within 60 s. good = latency bucket le=60; total = successes + timeouts.
Latency is measured up to *detection*, so it may overstate the true value by
up to POLL_INTERVAL seconds (2 s by default), which errs on the safe side.

Configuration (environment):
  ORDERS_API_URL, S3_ENDPOINT, S3_BUCKET (default cdc-events),
  S3_TOPIC_PREFIX (default cdc.public.orders),
  S3_CREDENTIALS_DIR (files access-key-id and secret-access-key),
  PROBE_INTERVAL (15), PROBE_TIMEOUT (120), POLL_INTERVAL (2), METRICS_PORT (9102)
"""

import datetime as dt
import gzip
import json
import logging
import os
import threading
import time
import urllib.error
import urllib.request
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Protocol

from prometheus_client import Counter, Gauge, Histogram, start_http_server

from .s3 import S3Client

log = logging.getLogger("prober")

LATENCY = Histogram(
    "cdc_probe_latency_seconds",
    "Time from creating a probe order to seeing its change event in S3.",
    buckets=(2.5, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300),
)
TIMEOUTS = Counter("cdc_probe_timeouts_total", "Probes not seen in S3 within the timeout.")
SENT = Counter("cdc_probe_sent_total", "Probe orders created.")
ERRORS = Counter("cdc_probe_errors_total", "Prober errors.", ["stage"])
PENDING = Gauge("cdc_probe_pending", "Probes waiting to appear in S3.")


class ObjectStore(Protocol):
    def list_keys(self, bucket: str, prefix: str) -> list[str]: ...
    def get_object(self, bucket: str, key: str) -> bytes: ...


@dataclass
class Prober:
    store: ObjectStore
    create_order: Callable[[str], None]
    bucket: str = "cdc-events"
    topic: str = "cdc.public.orders"
    timeout: float = 120.0
    clock: Callable[[], float] = time.time
    pending: dict[str, float] = field(default_factory=dict)  # customer_id -> sent at
    seen_keys: set[str] = field(default_factory=set)
    _lock: threading.Lock = field(default_factory=threading.Lock)

    def hour_prefix(self, ts: float) -> str:
        t = dt.datetime.fromtimestamp(ts, dt.timezone.utc)
        return f"{self.topic}/dt={t:%Y-%m-%d}/hr={t:%H}/"

    def send(self) -> str:
        customer = f"probe-{uuid.uuid4().hex[:12]}"
        sent_at = self.clock()
        self.create_order(customer)
        with self._lock:
            self.pending[customer] = sent_at
        SENT.inc()
        return customer

    def poll(self) -> list[tuple[str, float]]:
        """Scan new S3 objects for pending probes and record their latency.

        May raise (S3 unreachable). Expiry is a separate step, expire(), so
        probes still time out, and count as bad, while S3 is down."""
        found: list[tuple[str, float]] = []
        with self._lock:
            pending = dict(self.pending)
        if not pending:
            return found
        now = self.clock()
        # The sink names objects by the hour they are written in, so look at
        # every hour from the oldest pending probe up to now.
        prefixes, t = [], min(pending.values())
        while t <= now + 3600:
            prefixes.append(self.hour_prefix(t))
            t += 3600
        for prefix in dict.fromkeys(prefixes):
            for key in self.store.list_keys(self.bucket, prefix):
                if key in self.seen_keys:
                    continue
                body = gzip.decompress(self.store.get_object(self.bucket, key))
                self.seen_keys.add(key)
                for customer in self._probes_in(body, pending):
                    found.append((customer, self.clock() - pending.pop(customer)))
        with self._lock:
            for customer, latency in found:
                self.pending.pop(customer, None)
                LATENCY.observe(latency)
            PENDING.set(len(self.pending))
        self._forget_old_keys(now)
        return found

    def expire(self) -> int:
        """Count probes older than the timeout as failures. Never touches S3."""
        now, expired = self.clock(), 0
        with self._lock:
            for customer, sent_at in list(self.pending.items()):
                if now - sent_at > self.timeout:
                    del self.pending[customer]
                    TIMEOUTS.inc()
                    expired += 1
                    log.warning("probe %s not seen in S3 after %.0fs", customer, self.timeout)
            PENDING.set(len(self.pending))
        return expired

    @staticmethod
    def _probes_in(body: bytes, pending: dict[str, float]) -> list[str]:
        hits = []
        for line in body.splitlines():
            if b'"probe-' not in line:
                continue
            after = (json.loads(line).get("value") or {}).get("after") or {}
            if after.get("customer_id") in pending:
                hits.append(after["customer_id"])
        return hits

    def _forget_old_keys(self, now: float) -> None:
        keep = {self.hour_prefix(now - 3600 * i) for i in range(3)}
        self.seen_keys = {k for k in self.seen_keys if any(k.startswith(p) for p in keep)}


def _api_creator(base_url: str) -> Callable[[str], None]:
    def create(customer: str) -> None:
        body = json.dumps({"customer_id": customer, "amount_cents": 1, "currency": "EUR"}).encode()
        req = urllib.request.Request(f"{base_url}/orders", data=body, method="POST",
                                     headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=5) as resp:
            resp.read()
    return create


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    env = os.environ
    creds = Path(env.get("S3_CREDENTIALS_DIR", "/etc/cdc-prober/s3"))
    store = S3Client(env["S3_ENDPOINT"], (creds / "access-key-id").read_text().strip(),
                     (creds / "secret-access-key").read_text().strip())
    prober = Prober(store=store,
                    create_order=_api_creator(env.get("ORDERS_API_URL", "http://orders-api.orders:8080")),
                    bucket=env.get("S3_BUCKET", "cdc-events"),
                    topic=env.get("S3_TOPIC_PREFIX", "cdc.public.orders"),
                    timeout=float(env.get("PROBE_TIMEOUT", "120")))
    interval = float(env.get("PROBE_INTERVAL", "15"))
    poll_interval = float(env.get("POLL_INTERVAL", "2"))
    start_http_server(int(env.get("METRICS_PORT", "9102")))
    log.info("probing every %.0fs, timeout %.0fs", interval, prober.timeout)

    next_probe = 0.0
    while True:
        now = time.time()
        if now >= next_probe:
            next_probe = now + interval
            try:
                prober.send()
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                ERRORS.labels("api").inc()
                log.warning("could not create probe order: %s", exc)
        try:
            for customer, latency in prober.poll():
                log.info("probe %s visible in S3 after %.1fs", customer, latency)
        except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
            ERRORS.labels("s3").inc()
            log.warning("S3 poll failed: %s", exc)
        # Always runs, even when S3 is down: an outage must show up as timeouts.
        prober.expire()
        time.sleep(poll_interval)


if __name__ == "__main__":
    main()
