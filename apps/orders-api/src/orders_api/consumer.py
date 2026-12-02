"""orders-consumer: processes CDC events from Kafka; scaled by KEDA on lag.

Reads the Debezium change events in cdc.public.orders as consumer group
"orders-consumer" and does a fixed amount of (simulated) work per event, e.g.
the enrichment or fraud scoring a real downstream service would do. That makes
throughput per replica predictable, so the KEDA demo can show lag building
up and replicas being added (up to one per partition).

Delivery is at least once: an event's offset is stored only after it has
been processed, and committed in the background. On SIGTERM (KEDA scaling
down, rollouts) the consumer leaves the group cleanly so its partitions are
reassigned at once.

Configuration (environment):
  KAFKA_BOOTSTRAP_SERVERS (cdc-kafka-bootstrap.streaming:9092), KAFKA_TOPIC
  (cdc.public.orders), KAFKA_GROUP_ID (orders-consumer), PROCESSING_MS (50),
  METRICS_PORT (9103)
"""

import json
import logging
import os
import signal
import time
from dataclasses import dataclass, field

from prometheus_client import Counter, Histogram, start_http_server

log = logging.getLogger("consumer")

EVENTS = Counter("orders_consumer_events_total", "CDC events processed.", ["op"])
ERRORS = Counter("orders_consumer_errors_total", "Events that could not be processed.")
PROCESSING = Histogram(
    "orders_consumer_processing_seconds", "Time spent processing one event.",
    buckets=(0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 1),
)
# End-to-end age of an event when processed: now - Debezium's source commit time.
EVENT_AGE = Histogram(
    "orders_consumer_event_age_seconds", "Age of a change event when it is processed.",
    buckets=(1, 2.5, 5, 10, 30, 60, 120, 300, 600),
)

OPS = {"c": "create", "u": "update", "d": "delete", "r": "snapshot"}


@dataclass
class OrderStats:
    """What the consumer 'does' with each event: running per-status counts."""

    by_status: dict[str, int] = field(default_factory=dict)

    def apply(self, event: dict) -> str:
        op = OPS.get(event.get("op", ""), "unknown")
        after = event.get("after") or {}
        before = event.get("before") or {}
        if before.get("status"):
            self.by_status[before["status"]] = self.by_status.get(before["status"], 0) - 1
        if after.get("status"):
            self.by_status[after["status"]] = self.by_status.get(after["status"], 0) + 1
        return op


def process(raw: bytes | None, stats: OrderStats, work_seconds: float, now: float) -> str:
    """Parse one Kafka message value, update stats, simulate work. Returns the op."""
    if raw is None:  # tombstone
        return "tombstone"
    event = json.loads(raw)
    op = stats.apply(event)
    source_ms = (event.get("source") or {}).get("ts_ms")
    if source_ms:
        EVENT_AGE.observe(max(0.0, now - source_ms / 1000))
    if work_seconds > 0:
        time.sleep(work_seconds)
    return op


def main() -> None:  # pragma: no cover - needs a Kafka broker; exercised in the cluster
    from confluent_kafka import Consumer, KafkaException

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    env = os.environ
    work = float(env.get("PROCESSING_MS", "50")) / 1000
    start_http_server(int(env.get("METRICS_PORT", "9103")))
    consumer = Consumer({
        "bootstrap.servers": env.get("KAFKA_BOOTSTRAP_SERVERS", "cdc-kafka-bootstrap.streaming:9092"),
        "group.id": env.get("KAFKA_GROUP_ID", "orders-consumer"),
        "client.id": env.get("HOSTNAME", "orders-consumer"),
        "auto.offset.reset": "earliest",
        # At-least-once: store an offset only after its event is processed;
        # stored offsets are committed in the background.
        "enable.auto.offset.store": False,
        "enable.auto.commit": True,
        "auto.commit.interval.ms": 1000,
    })
    topic = env.get("KAFKA_TOPIC", "cdc.public.orders")
    consumer.subscribe([topic])
    log.info("consuming %s, %.0f ms of work per event", topic, work * 1000)

    running = True

    def stop(*_: object) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    stats = OrderStats()
    try:
        while running:
            msg = consumer.poll(1.0)
            if msg is None:
                continue
            if msg.error():
                log.warning("consume error: %s", msg.error())
                continue
            started = time.perf_counter()
            try:
                op = process(msg.value(), stats, work, time.time())
                EVENTS.labels(op).inc()
            except (ValueError, KeyError) as exc:
                ERRORS.inc()
                log.warning("skipping malformed event at %s[%s]@%s: %s",
                            msg.topic(), msg.partition(), msg.offset(), exc)
            PROCESSING.observe(time.perf_counter() - started)
            consumer.store_offsets(message=msg)
    except KafkaException as exc:
        log.error("kafka error: %s", exc)
        raise
    finally:
        # Commits stored offsets and leaves the group so partitions move at once.
        consumer.close()
        log.info("closed; status counts: %s", stats.by_status)


if __name__ == "__main__":
    main()
