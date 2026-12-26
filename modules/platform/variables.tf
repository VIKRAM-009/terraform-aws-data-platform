variable "project" {
  description = "Short project name used in resource names."
  type        = string
  default     = "weather"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,11}$", var.project))
    error_message = "project must be 2-12 lowercase letters or digits, starting with a letter."
  }
}

variable "environment" {
  description = "Environment name."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}

variable "cities" {
  description = "Cities to collect weather for, keyed by a lowercase id."
  type = map(object({
    latitude  = number
    longitude = number
  }))
}

variable "alert_emails" {
  description = "E-mail addresses that receive alerts and budget notifications."
  type        = list(string)
  default     = []
}

variable "monthly_budget_usd" {
  description = "Monthly AWS cost budget in USD, or null for none."
  type        = number
  default     = null
}

variable "schedules_enabled" {
  description = "Run ingestion and the Glue workflow on their daily schedules."
  type        = bool
  default     = true
}

variable "ingest_schedule" {
  description = "EventBridge Scheduler expression for ingestion (UTC)."
  type        = string
  default     = "cron(15 1 * * ? *)"
}

variable "glue_schedule" {
  description = "Glue cron expression for the processing workflow (UTC). Keep it after ingest_schedule."
  type        = string
  default     = "cron(0 2 * * ? *)"
}

variable "glue_worker_type" {
  description = "Glue worker type."
  type        = string
  default     = "G.1X"
}

variable "glue_number_of_workers" {
  description = "Workers per Glue job run."
  type        = number
  default     = 2
}

variable "layers" {
  description = "Lake layers and their retention; see the data_lake module."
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
}

variable "log_retention_days" {
  description = "Days to keep Lambda logs."
  type        = number
  default     = 30
}

variable "athena_bytes_scanned_cutoff" {
  description = "Per-query scan limit in bytes."
  type        = number
  default     = 10737418240
}

variable "kms_deletion_window_days" {
  description = "Waiting period before the lake key is deleted."
  type        = number
  default     = 30
}

variable "force_destroy" {
  description = "Allow `terraform destroy` to delete buckets that still hold data. Only for throwaway environments."
  type        = bool
  default     = false
}
