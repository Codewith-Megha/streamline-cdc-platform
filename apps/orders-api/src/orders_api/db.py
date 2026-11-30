"""Data access. The `orders` table is what Debezium captures."""

from typing import Protocol

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from .models import Order, OrderIn, OrderStatus

SCHEMA = """
CREATE TABLE IF NOT EXISTS orders (
    id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id  text        NOT NULL,
    amount_cents bigint      NOT NULL CHECK (amount_cents >= 0),
    currency     char(3)     NOT NULL DEFAULT 'EUR',
    status       text        NOT NULL DEFAULT 'created'
                 CHECK (status IN ('created', 'paid', 'shipped', 'cancelled')),
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now()
);
-- FULL replica identity makes Postgres log the whole old row on UPDATE/DELETE,
-- so CDC events carry a complete "before" image, not just the primary key.
ALTER TABLE orders REPLICA IDENTITY FULL;
"""

_COLUMNS = "id, customer_id, amount_cents, currency, status, created_at, updated_at"


class OrderRepository(Protocol):
    def create(self, order: OrderIn) -> Order: ...
    def get(self, order_id: int) -> Order | None: ...
    def update_status(self, order_id: int, status: OrderStatus) -> Order | None: ...
    def ping(self) -> bool: ...


class PostgresRepository:
    def __init__(self, dsn: str, min_size: int = 1, max_size: int = 5) -> None:
        # open=False + explicit open() so a missing database fails fast at startup.
        self._pool = ConnectionPool(
            dsn, min_size=min_size, max_size=max_size, open=False,
            kwargs={"row_factory": dict_row},
        )

    def open(self) -> None:
        self._pool.open(wait=True, timeout=30)
        with self._pool.connection() as conn:
            conn.execute(SCHEMA)

    def close(self) -> None:
        self._pool.close()

    def create(self, order: OrderIn) -> Order:
        with self._pool.connection() as conn:
            row = conn.execute(
                f"INSERT INTO orders (customer_id, amount_cents, currency) "
                f"VALUES (%s, %s, %s) RETURNING {_COLUMNS}",
                (order.customer_id, order.amount_cents, order.currency),
            ).fetchone()
        return Order(**row)

    def get(self, order_id: int) -> Order | None:
        with self._pool.connection() as conn:
            row = conn.execute(
                f"SELECT {_COLUMNS} FROM orders WHERE id = %s", (order_id,)
            ).fetchone()
        return Order(**row) if row else None

    def update_status(self, order_id: int, status: OrderStatus) -> Order | None:
        with self._pool.connection() as conn:
            row = conn.execute(
                f"UPDATE orders SET status = %s, updated_at = now() "
                f"WHERE id = %s RETURNING {_COLUMNS}",
                (status.value, order_id),
            ).fetchone()
        return Order(**row) if row else None

    def ping(self) -> bool:
        try:
            with self._pool.connection(timeout=2) as conn:
                conn.execute("SELECT 1")
            return True
        except Exception:  # noqa: BLE001 - any failure means "not ready"
            return False
