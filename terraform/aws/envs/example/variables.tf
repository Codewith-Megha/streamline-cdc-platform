variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-1"
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "streamline"
}

variable "environment" {
  description = "Environment name (dev, staging, prod), used in resource names and tags."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.environment))
    error_message = "environment: 2-16 lowercase letters, digits or hyphens."
  }
}

variable "azs" {
  description = "Availability zones, listed explicitly so the subnet layout never changes when AWS adds a zone. Must be in var.region."
  type        = list(string)
  default     = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
  default     = "10.40.0.0/16"
}

variable "single_nat_gateway" {
  description = "One NAT gateway instead of one per AZ (fine for dev, not for prod)."
  type        = bool
  default     = true
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version (must be on EKS standard support)."
  type        = string
  default     = "1.35"
}

variable "api_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint. Empty keeps it private."
  type        = list(string)
  default     = []
}

variable "cluster_admin_arns" {
  description = "IAM roles given cluster-admin (e.g. an SSO admin role and the CI deploy role)."
  type        = list(string)
  default     = []
}

variable "node_instance_types" {
  description = "Instance types for the managed node group."
  type        = list(string)
  default     = ["m6i.large"]
}
