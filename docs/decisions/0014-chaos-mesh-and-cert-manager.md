# 0014 — Chaos Mesh for fault injection, with cert-manager for its certificates

- **Status:** Accepted
- **Date:** 2026-12-03

## Context
Phase 6 has to show how the CDC pipeline behaves when parts of it fail, and
measure it rather than assume it. The faults that matter here:

- a Kafka node dies (3 KRaft nodes, replication factor 3, `min.insync.replicas` 2);
- the single Kafka Connect worker dies (it runs both the Debezium source and
  the S3 sink);
- the network to Postgres gets slow.

The experiments should be declarative YAML in git, and run on demand rather
than continuously.

## Decision
- **Chaos Mesh 2.8.9** (chart 2.8.9, images from `ghcr.io/chaos-mesh`), full
  profile only. One controller replica, a `chaos-daemon` per node using kind's
  containerd socket, no dashboard and no DNS server. Its namespace is
  `privileged` because the daemon enters other pods' network and PID
  namespaces.
- Experiments live in `chaos/*.yaml`. `make chaos EXPERIMENT=<name>`
  (`scripts/chaos-run.sh`) applies one, measures, removes it and writes a
  report to `chaos/reports/`. They are not synced by Argo CD, because a fault
  that self-heal re-applies is not an experiment.
- The runner measures **from the outside**. Every 5 s it sends a probe order
  through orders-api, then finds the S3 object each probe landed in and uses
  the object's `LastModified` time. It also samples the target pods and the
  firing alerts every 5 s. Freshness before the fault gives the baseline.
- **cert-manager v1.21.3** issues Chaos Mesh's certificates (chart value
  `webhook.certManager.enabled`): its CA, the admission-webhook certificate and
  the controller ↔ daemon mTLS pair. cainjector writes the CA into the webhook
  configurations.

### Why cert-manager
Without cert-manager, the Chaos Mesh chart generates its certificates in its
templates with `genCA`. With chart 2.8.9 a single render gives the webhook
configurations, the webhook server Secret and the daemon mTLS Secrets
**different CAs**. Every experiment was rejected with
`x509: certificate signed by unknown authority`. This happens with a plain
`helm template` too, so it is not an Argo CD problem. Under Argo CD it is worse
still: each render also changes the random `rollme` annotations, so self-heal
would restart the pods on every refresh.

Alternatives considered:

| Option | Why not |
|---|---|
| Ignore the generated fields in Argo CD | The very first render is already inconsistent |
| Certificates made by Terraform's `tls` provider, Chaos Mesh installed by Terraform | Takes Chaos Mesh out of GitOps; private keys in Terraform state and Helm release data |
| Drop Chaos Mesh, inject the faults with scripts | Loses declarative experiments; Chaos Mesh is in the stack |

cert-manager is the chart's supported mode, it is free and open source, and it
costs three small pods in the full profile only. It is also the standard way
to issue in-cluster certificates, so later work can reuse it.

## Consequences
- **+** Experiments are reviewable YAML. Results come with numbers and a
  timeline, measured the same way as the freshness SLO.
- **+** The certificates are issued once and renewed by cert-manager, with no
  drift in Argo CD.
- **−** Two more apps in the full profile (cert-manager and Chaos Mesh).
- **−** `NetworkChaos` uses `tc netem`, which needs the `sch_netem` kernel
  module on the Docker host. The runner stops with a clear message if the
  fault cannot be injected. The VM used for most results lacks it, so this
  experiment was measured on a WSL2 laptop instead (see the README).
