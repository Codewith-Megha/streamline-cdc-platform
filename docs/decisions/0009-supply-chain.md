# 0009 — Supply chain: scan, SBOM, sign in CI; verify at admission

- **Status:** Accepted
- **Date:** 2026-12-01

## Context
Before Phase 3, our two images (orders-api and Kafka Connect) were built on
the laptop and loaded straight into kind. Nothing proved what was running,
where it came from, or that it had been checked. The project brief asks for
Trivy, Checkov, gitleaks, an SBOM, cosign keyless signing, GHCR, and Kyverno
admitting only signed images. Everything must be free for a public repo.

## Decision

**CI (`.github/workflows/`), all actions pinned to commit SHAs:**

| Workflow | What it does | Fails the build on |
|---|---|---|
| `ci-iac.yml` (every push/PR) | gitleaks over the full history; `terraform fmt`/`validate`; tflint; Checkov (Terraform, Kubernetes, Helm, Dockerfiles, Actions); Trivy config; shellcheck; helm lint; kustomize build | any finding not skipped with a written reason in `.checkov.yaml` |
| `ci-app.yml` (app or image changes) | tests → build → **Trivy gate** → SARIF to code scanning → **Syft SPDX SBOM** → push `sha-<commit>` to GHCR → **cosign keyless sign** + SBOM **attestation** → verify | see the vulnerability gates below |
| `release.yml` (tag `vX.Y.Z`) | verifies the signature of `sha-<commit>`, then **re-tags the same digest** as `X.Y.Z` | signature verification failure |

**Vulnerability gates (fixable vulnerabilities only):**
- **orders-api, our code:** HIGH or CRITICAL fails the build. To keep it
  clean, the runtime image has no `pip` or `setuptools` and gets Debian
  security updates at build time.
- **kafka-connect, mostly vendored connector jars:** CRITICAL fails the build.
  HIGH goes to the GitHub Security tab.
  - Waivers live in `.trivyignore.yaml`. Each is scoped to one file path,
    explains why the issue can't be exploited here, and **expires**, which
    forces a review.
  - All 3 current waivers are in the Aiven S3 sink's bundled jars (Avro,
    parquet-avro, Netty server-side TLS). We use none of those code paths.

**Images are identified by digest, and built once.**
- CI publishes immutable `sha-<commit>` tags.
- GitOps pins `tag@digest` (`gitops/bootstrap/values.yaml`,
  `gitops/workloads/kafka-connect/base/connect.yaml`).
- Promoting a build means a reviewed git change to those values.
- Releases re-tag an existing digest; nothing is rebuilt.

**Keyless signing.**
- cosign uses the job's GitHub OIDC token to get a short-lived Fulcio
  certificate that names the workflow. The signature is recorded in the Rekor
  transparency log.
- There are no long-lived keys to store or rotate.

**Admission (Kyverno 1.20, `gitops/platform/policies/`):**
- **`verify-image-signatures`** (`ImageValidatingPolicy`): a
  `ghcr.io/codewith-megha/*` image runs only if it is signed by a workflow of
  this repository (issuer `token.actions.githubusercontent.com`, subject
  matching this repo's `.github/workflows/`). The image is then rewritten to
  the verified digest.
- **`require-requests-limits`** and **`disallow-latest-tag`**
  (`ValidatingPolicy`, CEL).
- System namespaces and `kyverno` itself are excluded.
- `failurePolicy: Fail`: if Kyverno is down, matching pods are not admitted.

## Consequences
- **+** What runs in the cluster can be traced to a commit, a CI run, a
  vulnerability scan and an SBOM. Checked in a run:
  - An unsigned artifact from our own GHCR repository was **denied**.
  - `nginx:latest` was **denied**.
  - A pod without limits was **denied**.
  - The CI-signed image was **admitted and pinned to its digest**.
- **+** No secrets are involved: no signing keys, and `GITHUB_TOKEN` only.
- **−** `make up` needs the images to exist on GHCR, so a fork must run CI
  first. Local builds (`make images`) are for scanning only; the cluster
  rejects them by design.
- **−** Updating a pinned image is a manual two-line change. Argo CD Image
  Updater or Renovate could automate it.
- **−** The signature policy accepts any workflow on any ref of this repo.
  Production would restrict it to `refs/heads/main` and release tags.
- **−** Upstream images (Strimzi, CloudNativePG, Argo, Kyverno) are pinned but
  their signatures are not verified. Most are cosign-signed upstream, so
  adding their identities is a natural next step.
- **−** No NetworkPolicies yet (`CKV2_K8S_6` is skipped with that reason).
  Planned with the Phase 6 hardening.
