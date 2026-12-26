variable "name_prefix" {
  description = "Prefix for every resource name, e.g. weather-dev."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key that encrypts query results."
  type        = string
}

variable "access_log_bucket" {
  description = "Bucket that receives the results bucket's access logs."
  type        = string
}

variable "bytes_scanned_cutoff" {
  description = "Cancel any query that scans more than this many bytes (cost guardrail)."
  type        = number
  default     = 10737418240 # 10 GiB

  validation {
    condition     = var.bytes_scanned_cutoff >= 10485760
    error_message = "Athena's minimum per-query cutoff is 10 MB (10485760 bytes)."
  }
}

variable "results_retention_days" {
  description = "Days to keep query results."
  type        = number
  default     = 30
}

variable "named_queries" {
  description = "Saved queries, keyed by name."
  type = map(object({
    database    = string
    description = string
    query       = string
  }))
  default = {}
}

variable "force_destroy" {
  description = "Let Terraform delete the workgroup and results bucket even when they hold queries and results."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Extra tags."
  type        = map(string)
  default     = {}
}
