"""HTTP API. Run with: uvicorn orders_api.main:app"""

import os
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Response, status

from . import __version__
from .db import OrderRepository, PostgresRepository
from .metrics import metrics_app, record_request
from .models import Order, OrderIn, StatusUpdate


def create_app(repo: OrderRepository) -> FastAPI:
    """Build the app around a repository, so tests can pass an in-memory fake."""

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        if isinstance(repo, PostgresRepository):
            repo.open()
        yield
        if isinstance(repo, PostgresRepository):
            repo.close()

    app = FastAPI(title="orders-api", version=__version__, lifespan=lifespan)
    app.middleware("http")(record_request)
    app.mount("/metrics", metrics_app)

    @app.get("/healthz")
    def healthz() -> dict:
        """Liveness: the process is up. Never touches the database.
        Reports the version, which makes a canary rollout easy to observe."""
        return {"status": "ok", "version": __version__}

    @app.get("/readyz")
    def readyz(response: Response) -> dict:
        """Readiness: the database answers."""
        if repo.ping():
            return {"status": "ready"}
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
        return {"status": "database unavailable"}

    @app.post("/orders", status_code=status.HTTP_201_CREATED)
    def create_order(order: OrderIn) -> Order:
        return repo.create(order)

    @app.get("/orders/{order_id}")
    def get_order(order_id: int) -> Order:
        found = repo.get(order_id)
        if found is None:
            raise HTTPException(status_code=404, detail="order not found")
        return found

    @app.patch("/orders/{order_id}")
    def update_order(order_id: int, update: StatusUpdate) -> Order:
        found = repo.update_status(order_id, update.status)
        if found is None:
            raise HTTPException(status_code=404, detail="order not found")
        return found

    return app


def database_url_from_env(env: dict[str, str] | None = None) -> str:
    """The Postgres connection URI (from CloudNativePG's generated Secret).

    DATABASE_URL_FILE (a mounted Secret file) is preferred over DATABASE_URL
    so the password never appears in the process environment.
    """
    env = os.environ if env is None else env
    path = env.get("DATABASE_URL_FILE")
    if path:
        with open(path, encoding="utf-8") as fh:
            return fh.read().strip()
    if "DATABASE_URL" in env:
        return env["DATABASE_URL"]
    raise RuntimeError("set DATABASE_URL_FILE or DATABASE_URL")


def _app_from_env() -> FastAPI:
    return create_app(PostgresRepository(database_url_from_env()))


# Module-level app for uvicorn; built lazily so importing in tests needs no env.
def __getattr__(name: str):
    if name == "app":
        return _app_from_env()
    raise AttributeError(name)
