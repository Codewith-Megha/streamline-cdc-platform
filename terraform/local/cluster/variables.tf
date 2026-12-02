variable "cluster_name" {
  description = "Name of the kind cluster. The kubeconfig context is kind-<cluster_name>."
  type        = string
  default     = "streamline"
}

variable "node_image" {
  description = "kindest/node image. Pinned by digest to the image published with kind v0.33.0."
  type        = string
  default     = "kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5"
}

variable "kubeconfig_path" {
  description = "Kubeconfig file the cluster's context is merged into."
  type        = string
  default     = "~/.kube/config"
}

variable "worker_count" {
  description = "Number of worker nodes (the control plane is always one node)."
  type        = number
  default     = 2
}

variable "argocd_host_port" {
  description = "Host port on 127.0.0.1 that forwards to the Argo CD UI (NodePort 30080)."
  type        = number
  default     = 8080
}

variable "orders_api_host_port" {
  description = "Host port on 127.0.0.1 that forwards to orders-api (NodePort 30081)."
  type        = number
  default     = 8081
}

variable "grafana_host_port" {
  description = "Host port on 127.0.0.1 that forwards to Grafana (NodePort 30300)."
  type        = number
  default     = 3000
}

variable "s3_host_port" {
  description = "Host port on 127.0.0.1 that forwards to the SeaweedFS S3 API (NodePort 30333)."
  type        = number
  default     = 8333
}

variable "seaweedfs_image" {
  description = "SeaweedFS image (S3-compatible object store). See docs/decisions/0002-seaweedfs-instead-of-minio.md."
  type        = string
  default     = "chrislusf/seaweedfs:4.55@sha256:7ca46aeae2f223b37e5d91593c17ab37738eec6df6ab69b48a0487f7643342b9"
}

variable "s3_buckets" {
  description = "Buckets SeaweedFS creates on startup if they do not exist."
  type        = list(string)
  default     = ["terraform-state", "cdc-events", "velero-backups"]
}

variable "s3_storage_size" {
  description = "Size of the PersistentVolumeClaim that backs the object store."
  type        = string
  default     = "10Gi"
}

# --- Host compatibility knobs ------------------------------------------------
# Both are empty by default. They exist for hosts that differ from a normal
# Docker Desktop / Linux + cgroup v2 laptop, e.g. rootless Docker or an old
# cgroup v1 kernel. Put them in a git-ignored *.auto.tfvars file, for example:
#
#   extra_kubeadm_config_patches    = ["kind: KubeletConfiguration\nfailCgroupV1: false\n"]
#   extra_containerd_config_patches = ["[plugins.\"io.containerd.grpc.v1.cri\"]\n  restrict_oom_score_adj = true\n"]

variable "extra_kubeadm_config_patches" {
  description = "Extra kubeadm config patches applied to every node (kind nodes[].kubeadmConfigPatches)."
  type        = list(string)
  default     = []
}

variable "extra_containerd_config_patches" {
  description = "Extra containerd config patches applied to every node (kind containerdConfigPatches)."
  type        = list(string)
  default     = []
}
