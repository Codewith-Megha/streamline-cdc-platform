# syntax=docker/dockerfile:1.7
# Kafka Connect image for Strimzi: the Strimzi Kafka image plus two connector
# plugins. Downloads are verified with pinned SHA-256 checksums, so a tampered
# or changed artifact fails the build.
#
# - Debezium PostgreSQL source (Apache-2.0). Checksum: Maven Central's published
#   SHA-1 was verified, then the SHA-256 below was recorded.
# - Aiven S3 sink (Apache-2.0). Aiven publishes no checksum; the SHA-256 below
#   was recorded on first download (trust on first use).
# Base pinned by tag and digest: Strimzi 1.3.1, Kafka 4.3.2.
FROM quay.io/strimzi/kafka:1.3.1-kafka-4.3.2@sha256:bc23e15a057a5e26e19b10eaa5be4d727b2483a1fe63f9645dcbeca4116d1013

ARG DEBEZIUM_VERSION=3.7.1.Final
ARG AIVEN_S3_VERSION=3.4.3

LABEL org.opencontainers.image.source="https://github.com/codewith-megha/streamline-cdc-platform" \
      org.opencontainers.image.description="Strimzi Kafka Connect with Debezium Postgres source and Aiven S3 sink"

USER root:root

ADD --checksum=sha256:0b2ec2bb5b84dacf4501773aca754bba05c299ca2ae278985f1af260460af955 \
    https://repo1.maven.org/maven2/io/debezium/debezium-connector-postgres/${DEBEZIUM_VERSION}/debezium-connector-postgres-${DEBEZIUM_VERSION}-plugin.tar.gz \
    /tmp/debezium-postgres.tar.gz
ADD --checksum=sha256:85661c4d3d49b85f4a65170a5c27464e4359760aa7140a24628e45323b6d7329 \
    https://github.com/Aiven-Open/cloud-storage-connectors-for-apache-kafka/releases/download/v${AIVEN_S3_VERSION}/s3-sink-connector-for-apache-kafka-${AIVEN_S3_VERSION}.tar \
    /tmp/aiven-s3-sink.tar

# Strimzi loads every directory under /opt/kafka/plugins as a separate plugin
# with its own classloader, so the two connectors' dependencies cannot clash.
RUN mkdir -p /opt/kafka/plugins/debezium-postgres /opt/kafka/plugins/aiven-s3-sink \
 && tar -xzf /tmp/debezium-postgres.tar.gz -C /opt/kafka/plugins/debezium-postgres --strip-components=1 \
 && tar -xf /tmp/aiven-s3-sink.tar -C /opt/kafka/plugins/aiven-s3-sink --strip-components=1 \
 && rm -f /tmp/debezium-postgres.tar.gz /tmp/aiven-s3-sink.tar

USER 1001
# Liveness/readiness are Kubernetes probes managed by Strimzi, not a Docker HEALTHCHECK.
