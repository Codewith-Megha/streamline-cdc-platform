# 0007 — Kafka Connect image: Debezium source, Aiven S3 sink, JSON

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
Kafka Connect needs two plugins: a Postgres CDC source and an S3 sink that
works with a non-AWS endpoint. Everything must be open source and pinned.

## Decision
- **Source:** Debezium PostgreSQL connector **3.7.1.Final** (Apache-2.0), using
  the built-in `pgoutput` decoder, so no Postgres extension is needed.
- **Sink:** Aiven S3 sink connector **3.4.3** (Apache-2.0).
  - The common Confluent S3 sink is under the Confluent Community License,
    which is not OSI open source, so it was ruled out.
  - The Aiven sink supports custom endpoints and path-style access, which
    SeaweedFS needs.
- **Image:** `images/kafka-connect/Dockerfile` adds both plugins to the Strimzi
  Kafka image with `ADD --checksum=sha256:…`.
  - Debezium's checksum was cross-checked against the SHA-1 Maven Central
    publishes.
  - Aiven publishes no checksum, so its SHA-256 was recorded on first
    download (trust on first use).
  - Strimzi's in-cluster `build` feature was not used because it needs a
    registry to push to.
- **Until Phase 3**, our images are built locally by `scripts/build-images.sh`
  and loaded into kind (`imagePullPolicy: IfNotPresent`). They use their
  future GHCR names, so Phase 3 only adds publishing, signing and policy.
- **Format:** JSON without embedded schemas, and the full Debezium envelope
  (`before`, `after`, `op`, `source`) as gzipped JSON Lines. Objects go to
  `s3://cdc-events/<topic>/dt=YYYY-MM-DD/hr=HH/` (Hive-style, UTC).
- **Freshness:** `offset.flush.interval.ms=10000`. The S3 sink writes a file on
  each commit, so data in S3 is at most about 10 s behind Kafka.

## Consequences
- **+** Plain JSON objects can be read with `zcat | jq`, or queried in place
  by Athena/DuckDB thanks to the Hive-style layout.
- **+** Supply chain: pinned versions and verified checksums. Phase 3 adds an
  SBOM, image scanning and signing.
- **−** No schema registry, so schema changes are not enforced. Production
  would use Avro or Protobuf with a registry (e.g. Apicurio, Apache-2.0).
- **−** A 10 s flush writes many small objects (about 18 per minute at the
  default load). Production would batch more and compact later.
