variable "name_prefix" {
  description = "Prefix for every resource name, e.g. weather-dev."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,22}[a-z0-9]$", var.name_prefix))
    error_message = "name_prefix must be 3-24 characters of lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "layers" {
  description = "Lake layers (one bucket each) and their retention. Days are counted from object creation."
  type = map(object({
    transition_to_ia_days      = optional(number)
    expiration_days            = optional(number)
    noncurrent_expiration_days = optional(number, 30)
  }))
  default = {
    bronze = { transition_to_ia_days = 30, expiration_days = 365 }
    silver = { transition_to_ia_days = 90 }
    gold   = {}
  }

  validation {
    condition     = alltrue([for name in keys(var.layers) : can(regex("^[a-z]+$", name))])
    error_message = "Layer names must be lowercase letters only, because they become part of bucket and database names."
  }

  validation {
    condition     = alltrue([for layer in ["bronze", "silver", "gold"] : contains(keys(var.layers), layer)])
    error_message = "The bronze, silver and gold layers are required; the pipeline reads and writes all three."
  }
}

variable "kms_deletion_window_days" {
  description = "Days KMS waits before deleting the lake key after it is scheduled for deletion."
  type        = number
  default     = 30

  validation {
    condition     = var.kms_deletion_window_days >= 7 && var.kms_deletion_window_days <= 30
    error_message = "kms_deletion_window_days must be between 7 and 30."
  }
}

variable "access_log_retention_days" {
  description = "Days to keep S3 server access logs."
  type        = number
  default     = 90
}

variable "force_destroy" {
  description = "Let Terraform delete buckets that still hold objects (only for throwaway environments)."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Extra tags for the lake's resources."
  type        = map(string)
  default     = {}
}
