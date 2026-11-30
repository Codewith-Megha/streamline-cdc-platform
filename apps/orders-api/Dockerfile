# syntax=docker/dockerfile:1
# orders-api + load generator (same image, different command).
# Base image pinned by version; Phase 3 adds digest pinning, SBOM and signing.
ARG PYTHON_IMAGE=python:3.14.10-slim-trixie

FROM ${PYTHON_IMAGE} AS build
WORKDIR /build
COPY requirements.txt .
# Install into an isolated venv that is copied into the runtime stage as-is.
# Optional build secret "ca": an extra CA bundle for networks behind a
# TLS-intercepting proxy (scripts/build-images.sh passes $EXTRA_CA_BUNDLE).
# It is mounted only for this step and never stored in the image.
RUN --mount=type=secret,id=ca,required=false \
    if [ -s /run/secrets/ca ]; then export PIP_CERT=/run/secrets/ca; fi \
 && python -m venv /venv \
 && /venv/bin/pip install --no-cache-dir -r requirements.txt

FROM ${PYTHON_IMAGE}
LABEL org.opencontainers.image.source="https://github.com/codewith-megha/streamline-cdc-platform" \
      org.opencontainers.image.description="orders-api: CDC source service for the Streamline platform" \
      org.opencontainers.image.licenses="NOASSERTION"
ENV PATH=/venv/bin:$PATH \
    PYTHONPATH=/app/src \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
COPY --from=build /venv /venv
COPY src /app/src
# Fixed non-root UID so Kubernetes can enforce runAsNonRoot.
USER 10001:10001
EXPOSE 8080
CMD ["uvicorn", "orders_api.main:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]
