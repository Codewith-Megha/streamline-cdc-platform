variable "name" {
  description = "Cluster name, also the prefix of its IAM roles and KMS alias."
  type        = string
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version. Use one on standard support: `aws eks describe-cluster-versions --status STANDARD_SUPPORT`."
  type        = string
  default     = "1.35"
}

variable "subnet_ids" {
  description = "Private subnets for the control plane ENIs and the nodes (at least 2 AZs)."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "EKS needs subnets in at least two availability zones."
  }
}

variable "public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint. Empty (the default) keeps the endpoint private: reach it over VPN, a bastion or CI runners in the VPC."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.public_access_cidrs, "0.0.0.0/0")
    error_message = "Do not open the API endpoint to the whole internet; list specific CIDRs."
  }
}

variable "admin_principal_arns" {
  description = "IAM roles/users given cluster-admin through EKS access entries."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  description = "Retention of the control plane logs in CloudWatch."
  type        = number
  default     = 365
}

variable "node_instance_types" {
  description = "Instance types for the managed node group. The full platform needed ~9.5 GiB on kind; 3 x m6i.large (8 GiB each) leaves headroom."
  type        = list(string)
  default     = ["m6i.large"]
}

variable "node_capacity_type" {
  description = "ON_DEMAND or SPOT."
  type        = string
  default     = "ON_DEMAND"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.node_capacity_type)
    error_message = "node_capacity_type must be ON_DEMAND or SPOT."
  }
}

variable "node_min_size" {
  description = "Minimum (and initial) number of nodes. 3 spreads Kafka's 3 brokers over 3 AZs."
  type        = number
  default     = 3
}

variable "node_max_size" {
  description = "Maximum number of nodes for the cluster autoscaler."
  type        = number
  default     = 6
}

variable "node_disk_gib" {
  description = "Root volume size per node (images, container logs, emptyDirs)."
  type        = number
  default     = 50
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}
