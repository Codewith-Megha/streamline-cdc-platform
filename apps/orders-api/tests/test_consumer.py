import json

from orders_api.consumer import OrderStats, process


def _event(op: str, before: str | None, after: str | None, ts_ms: int = 1_800_000_000_000) -> bytes:
    return json.dumps({
        "op": op,
        "before": {"status": before} if before else None,
        "after": {"status": after} if after else None,
        "source": {"ts_ms": ts_ms},
    }).encode()


def test_counts_follow_status_changes() -> None:
    stats = OrderStats()
    assert process(_event("c", None, "created"), stats, 0, 1_800_000_001.0) == "create"
    assert process(_event("u", "created", "paid"), stats, 0, 1_800_000_001.0) == "update"
    assert stats.by_status == {"created": 0, "paid": 1}


def test_snapshot_and_tombstone() -> None:
    stats = OrderStats()
    assert process(_event("r", None, "shipped"), stats, 0, 0) == "snapshot"
    assert process(None, stats, 0, 0) == "tombstone"
    assert stats.by_status == {"shipped": 1}


def test_malformed_event_raises() -> None:
    import pytest

    with pytest.raises(ValueError):
        process(b"not json", OrderStats(), 0, 0)
