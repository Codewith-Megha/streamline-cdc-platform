# syntax=docker/dockerfile:1
# orders-api + load generator (same image, different command).
#
# Supply chain:
# - The base image is pinned by tag *and* digest. Renovate/Dependabot-style bumps
#   change both together.
# - The runtime image contains no pip/setuptools (not needed at runtime, and
#   a frequent source of CVEs) and gets Debian security updates at build time.
# - CI scans the result with Trivy, generates an SPDX SBOM with Syft, and
#   signs both image and SBOM with cosign (keyless); see .github/workflows/ci-app.yml.

FROM python:3.14.10-slim-trixie@sha256:f57c4c23b985d95deea5bc5249e2f9c8a512b4cc9d5d3fd31900cbd2f5f0a604 AS build
WORKDIR /build
COPY requirements.txt .
# Install into an isolated venv that is copied into the runtime stage as-is.
# Optional build secret "ca": an extra CA bundle for networks behind a
# TLS-intercepting proxy (scripts/build-images.sh passes $EXTRA_CA_BUNDLE).
# It is mounted only for this step and never stored in the image.
RUN --mount=type=secret,id=ca,required=false \
    if [ -s /run/secrets/ca ]; then export PIP_CERT=/run/secrets/ca; fi \
 && python -m venv /venv \
 && /venv/bin/pip install --no-cache-dir -r requirements.txt \
 && /venv/bin/pip uninstall --yes pip

FROM python:3.14.10-slim-trixie@sha256:f57c4c23b985d95deea5bc5249e2f9c8a512b4cc9d5d3fd31900cbd2f5f0a604
LABEL org.opencontainers.image.source="https://github.com/codewith-megha/streamline-cdc-platform" \
      org.opencontainers.image.description="orders-api: CDC source service for the Streamline platform" \
      org.opencontainers.image.licenses="NOASSERTION"
# Security updates for the Debian base, then remove the system pip.
RUN apt-get update --error-on=any \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && python -m pip uninstall --yes --root-user-action=ignore pip
ENV PATH=/venv/bin:$PATH \
    PYTHONPATH=/app/src \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
COPY --from=build /venv /venv
COPY src /app/src
# Fixed non-root UID so Kubernetes can enforce runAsNonRoot.
USER 10001:10001
EXPOSE 8080
# Liveness/readiness are Kubernetes probes (/healthz, /readyz), not a Docker HEALTHCHECK.
CMD ["uvicorn", "orders_api.main:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]
