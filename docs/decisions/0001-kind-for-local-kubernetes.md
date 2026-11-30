# 0001 — kind for the local Kubernetes cluster

- **Status:** Accepted
- **Date:** 2026-11-30

## Context
The platform must run on a laptop with 12–16 GB RAM, cost nothing, and come up
with one command. It needs more than one node so that scheduling, pod
anti-affinity and node-failure chaos experiments mean something. The cluster
should be created by Terraform, like the rest of the infrastructure.

Options considered: kind, k3d (k3s in Docker), minikube, Docker Desktop's
built-in Kubernetes.

## Decision
Use **kind** (v0.33.0, Kubernetes v1.37.0 node image pinned by digest), with
1 control-plane and 2 worker nodes, created by the `tehcyx/kind` Terraform
provider.

## Consequences
- **+** Runs upstream Kubernetes (kubeadm), not a distribution, so behaviour matches
  EKS/GKE closely. It is also what the Kubernetes project uses for its own CI.
- **+** Multi-node clusters are cheap: each node is a container.
- **+** A mature Terraform provider exists, so `make up` is a plain `terraform apply`.
- **−** There is no built-in LoadBalancer or ingress. Services are exposed as
  NodePorts mapped to `127.0.0.1` through kind `extraPortMappings`.
- **−** Kubernetes ≥ 1.35 refuses to start on cgroup v1 hosts by default, and
  rootless Docker needs `restrict_oom_score_adj`. Both are handled by opt-in
  Terraform variables (`extra_kubeadm_config_patches`,
  `extra_containerd_config_patches`), documented in the README.
- k3d would use slightly less RAM, but it runs k3s rather than upstream
  Kubernetes. Revisit k3d if the 8 GB lite profile (Phase 5) cannot fit.
