variable "kubeconfig_path" {
  description = "Kubeconfig that holds the kind context."
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "kubeconfig context of the kind cluster (output of the cluster stack)."
  type        = string
  default     = "kind-streamline"
}

variable "argocd_chart_version" {
  description = "argo-helm argo-cd chart version (10.20.0 ships Argo CD v3.6.3)."
  type        = string
  default     = "10.20.0"
}

variable "gitops_repo_url" {
  description = "Git repository Argo CD syncs from. Must be reachable from the cluster."
  type        = string
  default     = "https://github.com/codewith-megha/streamline-cdc-platform.git"
}

variable "gitops_revision" {
  description = "Branch, tag or commit Argo CD tracks. `make up` passes the current branch."
  type        = string
  default     = "main"
}

variable "profile" {
  description = "Platform profile: \"full\" (16 GB laptop) or \"lite\" (8 GB: one Kafka broker, no monitoring). See gitops/bootstrap/values.yaml."
  type        = string
  default     = "full"
  validation {
    condition     = contains(["full", "lite"], var.profile)
    error_message = "profile must be \"full\" or \"lite\"."
  }
}

variable "argocd_extra_values" {
  description = "Extra Helm values (YAML strings) merged after values/argocd.yaml, e.g. for a corporate proxy."
  type        = list(string)
  default     = []
}
