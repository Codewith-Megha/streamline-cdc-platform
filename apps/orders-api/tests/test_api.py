from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

from orders_api.main import create_app
from orders_api.models import Order, OrderIn, OrderStatus


class FakeRepository:
    """In-memory stand-in for PostgresRepository."""

    def __init__(self, healthy: bool = True) -> None:
        self.orders: dict[int, Order] = {}
        self.healthy = healthy

    def create(self, order: OrderIn) -> Order:
        now = datetime.now(timezone.utc)
        new = Order(id=len(self.orders) + 1, status=OrderStatus.created,
                    created_at=now, updated_at=now, **order.model_dump())
        self.orders[new.id] = new
        return new

    def get(self, order_id: int) -> Order | None:
        return self.orders.get(order_id)

    def update_status(self, order_id: int, status: OrderStatus) -> Order | None:
        if order_id not in self.orders:
            return None
        updated = self.orders[order_id].model_copy(update={"status": status})
        self.orders[order_id] = updated
        return updated

    def ping(self) -> bool:
        return self.healthy


@pytest.fixture
def client() -> TestClient:
    return TestClient(create_app(FakeRepository()))


def test_create_and_get_order(client: TestClient) -> None:
    created = client.post("/orders", json={"customer_id": "c1", "amount_cents": 1999})
    assert created.status_code == 201
    body = created.json()
    assert body["status"] == "created"
    assert body["currency"] == "EUR"

    fetched = client.get(f"/orders/{body['id']}")
    assert fetched.status_code == 200
    assert fetched.json()["amount_cents"] == 1999


def test_update_status(client: TestClient) -> None:
    order_id = client.post("/orders", json={"customer_id": "c1", "amount_cents": 1}).json()["id"]
    resp = client.patch(f"/orders/{order_id}", json={"status": "paid"})
    assert resp.status_code == 200
    assert resp.json()["status"] == "paid"


@pytest.mark.parametrize("payload", [
    {"customer_id": "", "amount_cents": 1},
    {"customer_id": "c1", "amount_cents": -5},
    {"customer_id": "c1", "amount_cents": 1, "currency": "euro"},
])
def test_rejects_invalid_orders(client: TestClient, payload: dict) -> None:
    assert client.post("/orders", json=payload).status_code == 422


def test_rejects_unknown_status(client: TestClient) -> None:
    order_id = client.post("/orders", json={"customer_id": "c1", "amount_cents": 1}).json()["id"]
    assert client.patch(f"/orders/{order_id}", json={"status": "lost"}).status_code == 422


def test_missing_order_is_404(client: TestClient) -> None:
    assert client.get("/orders/999").status_code == 404
    assert client.patch("/orders/999", json={"status": "paid"}).status_code == 404


def test_health_and_readiness() -> None:
    healthy = TestClient(create_app(FakeRepository(healthy=True)))
    assert healthy.get("/healthz").status_code == 200
    assert healthy.get("/healthz").json()["version"]
    assert healthy.get("/readyz").status_code == 200

    db_down = TestClient(create_app(FakeRepository(healthy=False)))
    assert db_down.get("/healthz").status_code == 200  # liveness ignores the DB
    assert db_down.get("/readyz").status_code == 503


def test_database_url_prefers_file(tmp_path) -> None:
    from orders_api.main import database_url_from_env

    secret = tmp_path / "uri"
    secret.write_text("postgresql://from-file\n")
    assert database_url_from_env({"DATABASE_URL_FILE": str(secret),
                                  "DATABASE_URL": "postgresql://from-env"}) == "postgresql://from-file"
    assert database_url_from_env({"DATABASE_URL": "postgresql://from-env"}) == "postgresql://from-env"
    with pytest.raises(RuntimeError):
        database_url_from_env({})


def test_metrics_count_requests_by_route_template(client: TestClient) -> None:
    order_id = client.post("/orders", json={"customer_id": "m1", "amount_cents": 5}).json()["id"]
    client.get(f"/orders/{order_id}")
    client.get("/orders/424242")  # 404
    body = client.get("/metrics/").text
    assert 'http_requests_total{method="GET",route="/orders/{order_id}",status="200"}' in body
    assert 'http_requests_total{method="GET",route="/orders/{order_id}",status="404"}' in body
    assert 'route="/metrics' not in body  # scrapes are not counted


def test_loadgen_stops_after_duration(monkeypatch) -> None:
    from orders_api import loadgen

    calls = []
    monkeypatch.setattr(loadgen, "_call", lambda method, url, body=None: calls.append(method) or
                        {"id": len(calls), "status": "created"})
    sent = loadgen.run("http://x", rate=200, duration=0.2)
    assert 0 < sent <= 60  # stopped by the deadline, not by an iteration count
