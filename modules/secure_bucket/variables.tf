variable "bucket_name" {
  description = "Globally unique name of the bucket."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket_name)) && !strcontains(var.bucket_name, "..")
    error_message = "Bucket names must be 3-63 characters of lowercase letters, digits, dots and hyphens, and start and end with a letter or digit."
  }
}

variable "kms_key_arn" {
  description = "KMS key used for default encryption. Leave null to use SSE-S3 (AES256)."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Allow Terraform to delete the bucket even when it still holds objects. Keep false outside throwaway environments."
  type        = bool
  default     = false
}

variable "versioning_enabled" {
  description = "Turn on object versioning."
  type        = bool
  default     = true
}

variable "lifecycle_rules" {
  description = "Lifecycle rules. Each rule applies to objects under its prefix (empty prefix = whole bucket)."
  type = list(object({
    id                              = string
    prefix                          = optional(string, "")
    transition_to_ia_days           = optional(number)
    transition_to_glacier_days      = optional(number)
    expiration_days                 = optional(number)
    noncurrent_expiration_days      = optional(number)
    abort_incomplete_multipart_days = optional(number, 7)
  }))
  default = []

  validation {
    condition     = alltrue([for r in var.lifecycle_rules : r.transition_to_ia_days == null || try(r.transition_to_ia_days >= 30, false)])
    error_message = "S3 only allows a transition to STANDARD_IA after at least 30 days."
  }

  validation {
    condition     = length(distinct([for r in var.lifecycle_rules : r.id])) == length(var.lifecycle_rules)
    error_message = "Lifecycle rule ids must be unique."
  }
}

variable "access_logging_enabled" {
  description = "Send S3 server access logs for this bucket to access_log_bucket."
  type        = bool
  default     = false
}

variable "access_log_bucket" {
  description = "Name of the bucket that receives the access logs. Required when access_logging_enabled is true."
  type        = string
  default     = null
}

variable "log_source_bucket_names" {
  description = "Names of buckets allowed to deliver their server access logs into this bucket. Set only on a log bucket."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags added to the bucket (on top of the provider's default tags)."
  type        = map(string)
  default     = {}
}
