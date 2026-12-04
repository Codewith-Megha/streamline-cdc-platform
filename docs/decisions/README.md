# Architecture Decision Records

Short records of the decisions that shape this platform, in the
[Michael Nygard format](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions):
context, decision, consequences. A superseded record is kept and marked, not deleted.

| # | Decision | Status |
|---|---|---|
| [0001](0001-kind-for-local-kubernetes.md) | kind for the local Kubernetes cluster | Accepted |
| [0002](0002-seaweedfs-instead-of-minio.md) | SeaweedFS instead of MinIO for S3-compatible storage | Accepted |
| [0003](0003-terraform-state-layout.md) | Two Terraform stacks; S3 backend in the cluster after bootstrap | Accepted |
| [0004](0004-argocd-app-of-apps.md) | Argo CD app-of-apps, rendered as a Helm chart | Accepted |
| [0005](0005-strimzi-kafka-kraft.md) | Strimzi for Kafka, in KRaft mode with three dual-role nodes | Accepted |
| [0006](0006-cloudnativepg.md) | CloudNativePG for Postgres | Accepted |
| [0007](0007-kafka-connect-image-and-connectors.md) | Kafka Connect image: Debezium source, Aiven S3 sink, JSON | Accepted |
| [0008](0008-cdc-credentials.md) | How the CDC pipeline gets its credentials | Accepted |
| [0009](0009-supply-chain.md) | Supply chain: scan, SBOM, sign in CI; verify at admission | Accepted |
| [0010](0010-argo-rollouts-canary.md) | Canary releases with Argo Rollouts | Accepted |
| [0011](0011-observability-and-slo.md) | Observability: kube-prometheus-stack and a black-box freshness SLO | Accepted |
| [0012](0012-keda-lag-autoscaling.md) | KEDA: scale the CDC consumer on Kafka consumer-group lag | Accepted |
| [0013](0013-rightsizing-and-lite-profile.md) | Right-sizing with VPA/Goldilocks, and an 8 GB lite profile | Accepted |
| [0014](0014-chaos-mesh-and-cert-manager.md) | Chaos Mesh for fault injection, with cert-manager for its certificates | Accepted |
| [0015](0015-velero-dr-drill.md) | Velero backups and a scripted DR drill for the orders namespace | Accepted |
| [0016](0016-aws-ready-iac.md) | AWS-ready Terraform modules (VPC, EKS, IRSA, S3), validate-only | Accepted |
