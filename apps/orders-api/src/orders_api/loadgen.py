"""Load generator: creates orders and moves some through their lifecycle,
producing a steady stream of INSERT and UPDATE events for CDC.

Configuration (environment):
  ORDERS_API_URL     base URL of orders-api (default http://orders-api:8080)
  ORDERS_PER_SECOND  target rate of new orders (default 2)
"""

import json
import logging
import os
import random
import time
import urllib.error
import urllib.request

log = logging.getLogger("loadgen")
NEXT_STATUS = {"created": "paid", "paid": "shipped"}


def _call(method: str, url: str, body: dict | None = None) -> dict:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        url, data=data, method=method, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.load(resp)


def run(base_url: str, rate: float, iterations: int | None = None) -> None:
    interval = 1.0 / rate if rate > 0 else 1.0
    recent: list[dict] = []
    done = 0
    while iterations is None or done < iterations:
        started = time.monotonic()
        try:
            order = _call("POST", f"{base_url}/orders", {
                "customer_id": f"cust-{random.randint(1, 500):04d}",
                "amount_cents": random.randint(100, 50_000),
                "currency": random.choice(["EUR", "USD", "GBP"]),
            })
            recent = (recent + [order])[-50:]
            # Roughly half the time, advance an earlier order's status (UPDATE event).
            if random.random() < 0.5:
                victim = random.choice(recent)
                nxt = NEXT_STATUS.get(victim["status"])
                if nxt:
                    victim.update(_call("PATCH", f"{base_url}/orders/{victim['id']}",
                                        {"status": nxt}))
        except (urllib.error.URLError, TimeoutError, ValueError) as exc:
            log.warning("request failed: %s", exc)
        done += 1
        time.sleep(max(0.0, interval - (time.monotonic() - started)))


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    base_url = os.environ.get("ORDERS_API_URL", "http://orders-api:8080").rstrip("/")
    rate = float(os.environ.get("ORDERS_PER_SECOND", "2"))
    log.info("generating %.1f orders/s against %s", rate, base_url)
    run(base_url, rate)


if __name__ == "__main__":
    main()
