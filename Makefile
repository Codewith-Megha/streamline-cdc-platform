# Streamline CDC platform — entry points.
# Run `make help` for the list of targets.

SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

CLUSTER_NAME ?= streamline
KUBE_CONTEXT := kind-$(CLUSTER_NAME)
# full (16 GB laptop) or lite (8 GB: one Kafka broker, no monitoring):
#   PROFILE=lite make up
PROFILE ?= full
export CLUSTER_NAME PROFILE

TF_DIRS := $(sort $(dir $(wildcard terraform/*/*/*.tf terraform/aws/*/*/*.tf)))
KUSTOMIZE_DIRS := $(shell find gitops -name kustomization.yaml -exec dirname {} \;)
APP_DIR := apps/orders-api
VENV := $(APP_DIR)/.venv
TF_CLUSTER := terraform -chdir=terraform/local/cluster

.PHONY: help
help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

.PHONY: prereqs
prereqs: ## Check required tools, Docker and available memory
	@scripts/check-prereqs.sh

.PHONY: up
up: prereqs ## Create everything and wait until all apps are synced (PROFILE=lite for 8 GB laptops)
	@scripts/bootstrap.sh

.PHONY: down
down: ## Delete the cluster and everything in it
	@scripts/teardown.sh

.PHONY: demo
demo: ## Insert an order and time how long it takes to land in the S3 bucket
	@scripts/demo.sh

.PHONY: images
images: ## Build our images locally and scan them with the CI gates (not used by the cluster)
	@scripts/build-images.sh

.PHONY: test
test: $(VENV)/.installed ## Run the orders-api unit tests
	cd $(APP_DIR) && .venv/bin/python -m pytest -q tests

$(VENV)/.installed: $(APP_DIR)/requirements.txt $(APP_DIR)/requirements-dev.txt
	python3 -m venv $(VENV)
	$(VENV)/bin/pip install -q -r $(APP_DIR)/requirements-dev.txt
	touch $@

.PHONY: scale-demo
scale-demo: ## Burst load and watch KEDA scale orders-consumer on Kafka lag (BURST_RATE=40 BURST_SECONDS=180)
	@scripts/scale-demo.sh

.PHONY: rightsizing
rightsizing: ## Show VPA/Goldilocks resource recommendations
	@scripts/rightsizing-report.sh

.PHONY: goldilocks
goldilocks: ## Open the Goldilocks dashboard on http://127.0.0.1:8085 (Ctrl-C to stop)
	@echo "Goldilocks: http://127.0.0.1:8085"
	@kubectl --context $(KUBE_CONTEXT) -n rightsizing port-forward svc/goldilocks-dashboard 8085:80

.PHONY: chaos
chaos: ## Run a Chaos Mesh experiment and measure its impact (EXPERIMENT=connect-worker-kill; see chaos/)
	@scripts/chaos-run.sh

.PHONY: dr-test
dr-test: ## DR drill: Velero backup of the orders namespace, delete it, restore, measure RTO/RPO
	@scripts/dr-test.sh

.PHONY: slo
slo: ## Print the CDC freshness SLI and probe latency percentiles (WINDOW=1h)
	@scripts/measure-lag.sh

.PHONY: grafana-password
grafana-password: ## Print the Grafana admin password (http://127.0.0.1:3000, user admin)
	@kubectl --context $(KUBE_CONTEXT) -n monitoring get secret grafana \
		-o jsonpath='{.data.admin-password}' | base64 -d; echo

.PHONY: alerts-discord
alerts-discord: ## Send alerts to a Discord webhook (prompts for the URL; stored as a Secret, not in git)
	@scripts/set-alert-webhook.sh discord

.PHONY: alerts-slack
alerts-slack: ## Send alerts to a Slack incoming webhook (prompts for the URL)
	@scripts/set-alert-webhook.sh slack

.PHONY: status
status: ## Show nodes, Argo CD apps and unhealthy pods
	@scripts/status.sh

.PHONY: argocd-password
argocd-password: ## Print the Argo CD admin password
	@kubectl --context $(KUBE_CONTEXT) -n argocd get secret argocd-initial-admin-secret \
		-o jsonpath='{.data.password}' | base64 -d; echo

.PHONY: s3-credentials
s3-credentials: ## Print export lines for the in-cluster S3 credentials
	@echo "export AWS_ACCESS_KEY_ID=$$($(TF_CLUSTER) output -raw s3_access_key_id)"
	@echo "export AWS_SECRET_ACCESS_KEY=$$($(TF_CLUSTER) output -raw s3_secret_access_key)"
	@echo "export AWS_ENDPOINT_URL=$$($(TF_CLUSTER) output -raw s3_endpoint)"

.PHONY: lint
# Validation uses its own data dir so it never touches the real (S3) backend.
lint: ## Static checks: terraform (fmt, validate, tflint), helm, kustomize, shellcheck, promtool rule checks and tests
	terraform fmt -check -recursive terraform
	@for d in $(TF_DIRS); do \
		echo "terraform validate $$d"; \
		TF_DATA_DIR=.terraform-lint terraform -chdir=$$d init -backend=false -input=false >/dev/null; \
		TF_DATA_DIR=.terraform-lint terraform -chdir=$$d validate; \
	done
	@if command -v tflint >/dev/null; then \
		tflint --init --config "$(CURDIR)/.tflint.hcl" >/dev/null && \
		tflint --recursive --config "$(CURDIR)/.tflint.hcl" --format compact; \
	else echo "tflint not installed: skipping tflint (CI runs it)"; fi
	@if command -v helm >/dev/null; then \
		helm lint terraform/local/bootstrap/charts/root-app --set repoURL=https://example.invalid; \
		helm lint gitops/bootstrap --set repoURL=https://example.invalid; \
		helm lint charts/orders-api --strict --set image.tag=sha-lint000; \
	else echo "helm not installed: skipping helm lint"; fi
	@for d in $(KUSTOMIZE_DIRS); do echo "kustomize build $$d"; kubectl kustomize $$d >/dev/null; done
	@if command -v shellcheck >/dev/null; then shellcheck -x scripts/*.sh; \
	else echo "shellcheck not installed: skipping"; fi
	@scripts/check-prom-rules.sh
	@python3 scripts/check-embedded-configs.py gitops observability
