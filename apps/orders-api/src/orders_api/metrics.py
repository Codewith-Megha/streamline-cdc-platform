"""Prometheus metrics for orders-api (exposed on /metrics)."""

import time

from prometheus_client import Counter, Histogram, make_asgi_app
from starlette.requests import Request

# RED metrics: Rate, Errors, Duration. Labels use the route *template*
# (e.g. /orders/{order_id}) so cardinality stays bounded.
REQUESTS = Counter(
    "http_requests_total", "HTTP requests handled.", ["method", "route", "status"]
)
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency.",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5),
)
# Probes and scrapes would drown out real traffic.
_SKIP = {"/metrics", "/healthz", "/readyz"}


async def record_request(request: Request, call_next):
    started = time.perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        route = request.scope.get("route")
        path = getattr(route, "path", "unmatched")
        if path not in _SKIP:
            REQUESTS.labels(request.method, path, str(status)).inc()
            LATENCY.labels(request.method, path).observe(time.perf_counter() - started)


metrics_app = make_asgi_app()
