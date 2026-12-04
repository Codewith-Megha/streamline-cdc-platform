variable "name" {
  description = "IAM role name."
  type        = string
}

variable "oidc_provider_arn" {
  description = "ARN of the cluster's IAM OIDC provider (eks module output)."
  type        = string
}

variable "oidc_issuer_url" {
  description = "The cluster's OIDC issuer URL, with or without https:// (eks module output)."
  type        = string
}

variable "namespace" {
  description = "Namespace of the service account allowed to assume the role."
  type        = string
}

variable "service_account" {
  description = "Name of the service account allowed to assume the role."
  type        = string
}

variable "policy_json" {
  description = "Inline IAM policy (JSON) with the role's permissions. Null for none."
  type        = string
  default     = null
}

variable "managed_policy_arns" {
  description = "AWS managed policies to attach."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}
