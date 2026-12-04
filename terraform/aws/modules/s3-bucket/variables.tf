variable "name" {
  description = "Globally unique bucket name."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.name))
    error_message = "Bucket names are 3-63 characters: lowercase letters, digits, dots and hyphens."
  }
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key for default encryption. Null means SSE-S3, which only a server access log bucket should use."
  type        = string
  default     = null
}

variable "access_log_bucket" {
  description = "Bucket that receives server access logs. Null disables logging (only for the log bucket itself)."
  type        = string
  default     = null
}

variable "noncurrent_version_days" {
  description = "Days to keep old object versions after they are overwritten or deleted."
  type        = number
  default     = 30
}

variable "transition_to_ia_days" {
  description = "Move current objects to STANDARD_IA after this many days. 0 disables it."
  type        = number
  default     = 0
}

variable "object_lock_days" {
  description = "Default Object Lock retention (governance mode) in days. 0 disables Object Lock. Can only be enabled when the bucket is created."
  type        = number
  default     = 0
}

variable "extra_policy_json" {
  description = "Additional bucket policy statements (JSON), merged with the TLS-only statement."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}
