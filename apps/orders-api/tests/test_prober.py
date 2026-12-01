import datetime as dt
import gzip
import json

import pytest

from orders_api.prober import LATENCY, TIMEOUTS, Prober
from orders_api.s3 import sign_get


class FakeClock:
    def __init__(self, t: float) -> None:
        self.t = t

    def __call__(self) -> float:
        return self.t


class FakeStore:
    def __init__(self) -> None:
        self.objects: dict[str, bytes] = {}

    def put_events(self, key: str, customers: list[str]) -> None:
        lines = [json.dumps({"value": {"op": "c", "after": {"customer_id": c}}}) for c in customers]
        self.objects[key] = gzip.compress("\n".join(lines).encode())

    def list_keys(self, bucket: str, prefix: str) -> list[str]:
        return sorted(k for k in self.objects if k.startswith(prefix))

    def get_object(self, bucket: str, key: str) -> bytes:
        return self.objects[key]


def _sample(metric, suffix: str = "") -> float:
    for m in metric.collect():
        for s in m.samples:
            if s.name.endswith(suffix) and not s.labels:
                return s.value
    return 0.0


def test_probe_found_in_s3_records_latency() -> None:
    clock, store, created = FakeClock(1_800_000_000.0), FakeStore(), []
    prober = Prober(store=store, create_order=created.append, clock=clock)
    customer = prober.send()
    assert created == [customer]

    clock.t += 7
    store.put_events(prober.hour_prefix(clock.t) + "0000000000-0001.jsonl.gz", ["cust-1", customer])
    before = _sample(LATENCY, "_count")
    found = prober.poll()

    assert [c for c, _ in found] == [customer]
    assert found[0][1] == pytest.approx(7)
    assert _sample(LATENCY, "_count") == before + 1
    assert prober.pending == {}


def test_objects_are_read_once_and_probes_time_out() -> None:
    clock, store = FakeClock(1_800_000_000.0), FakeStore()
    prober = Prober(store=store, create_order=lambda c: None, clock=clock, timeout=60)
    prober.send()
    store.put_events(prober.hour_prefix(clock.t) + "0000000000-0001.jsonl.gz", ["cust-1"])

    clock.t += 30
    assert prober.poll() == []
    assert len(prober.seen_keys) == 1

    before = _sample(TIMEOUTS, "_total")
    clock.t += 31
    prober.poll()
    assert prober.expire() == 1
    assert prober.pending == {}
    assert _sample(TIMEOUTS, "_total") == before + 1


def test_probes_time_out_while_s3_is_down() -> None:
    """Regression: with S3 unreachable, poll() raises. Probes must still expire,
    or an object-store outage would never show up in the SLI."""

    class DownStore(FakeStore):
        def list_keys(self, bucket: str, prefix: str) -> list[str]:
            raise ConnectionRefusedError("S3 is down")

    clock = FakeClock(1_800_000_000.0)
    prober = Prober(store=DownStore(), create_order=lambda c: None, clock=clock, timeout=60)
    prober.send()
    clock.t += 61
    before = _sample(TIMEOUTS, "_total")
    with pytest.raises(ConnectionRefusedError):
        prober.poll()
    assert prober.expire() == 1
    assert _sample(TIMEOUTS, "_total") == before + 1


def test_hour_rollover_is_scanned() -> None:
    clock, store = FakeClock(1_800_003_590.0), FakeStore()  # 10 s before a full hour
    prober = Prober(store=store, create_order=lambda c: None, clock=clock)
    customer = prober.send()
    clock.t += 20
    store.put_events(prober.hour_prefix(clock.t) + "0000000001-0005.jsonl.gz", [customer])
    assert [c for c, _ in prober.poll()] == [customer]


@pytest.mark.parametrize("url", [
    "http://seaweedfs:8333/cdc-events?list-type=2&prefix=cdc.public.orders%2Fdt%3D2026-12-01%2F",
    "http://seaweedfs:8333/cdc-events/cdc.public.orders/dt%3D2026-12-01/hr%3D09/0000000001-00000000000000000042.jsonl.gz",
])
def test_sigv4_matches_botocore(url: str) -> None:
    botocore = pytest.importorskip("botocore")
    from botocore.auth import S3SigV4Auth
    from botocore.awsrequest import AWSRequest
    from botocore.credentials import Credentials

    now = dt.datetime(2026, 12, 1, 9, 30, 0, tzinfo=dt.timezone.utc)
    ours = sign_get(url, "AKIDEXAMPLE", "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY", "us-east-1", now)

    request = AWSRequest(method="GET", url=url, headers={"x-amz-content-sha256": ours["x-amz-content-sha256"]})
    signer = S3SigV4Auth(Credentials("AKIDEXAMPLE", "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY"), "s3", "us-east-1")
    signer._get_current_datetime = lambda: now.replace(tzinfo=None)  # pin the clock
    import botocore.auth as auth_mod
    original = getattr(auth_mod, "get_current_datetime", None)
    if original is not None:
        auth_mod.get_current_datetime = lambda *a, **k: now.replace(tzinfo=None)
    try:
        signer.add_auth(request)
    finally:
        if original is not None:
            auth_mod.get_current_datetime = original
    assert request.headers["X-Amz-Date"] == ours["x-amz-date"]
    assert request.headers["Authorization"] == ours["authorization"]


def test_slo_bucket_label_matches_the_recording_rules() -> None:
    """observability/rules/slo-cdc-freshness.yaml selects le="60.0" (the format
    prometheus_client exports and Prometheus 3 stores). If this changes, the SLO
    rules silently return nothing, so keep the two in sync."""
    from pathlib import Path

    from prometheus_client import generate_latest

    exported = generate_latest().decode()
    assert 'cdc_probe_latency_seconds_bucket{le="60.0"}' in exported
    rules = Path(__file__).resolve().parents[3] / "observability/rules/slo-cdc-freshness.yaml"
    if rules.exists():  # not present in the Docker build context
        assert 'cdc_probe_latency_seconds_bucket{le="60.0"}' in rules.read_text()
