variable "name_prefix" {
  description = "Prefix for every resource name, e.g. weather-dev."
  type        = string
}

variable "buckets" {
  description = "Lake buckets keyed by layer; bronze, silver and gold are required."
  type = map(object({
    name = string
    arn  = string
  }))

  validation {
    condition     = alltrue([for layer in ["bronze", "silver", "gold"] : contains(keys(var.buckets), layer)])
    error_message = "buckets must contain bronze, silver and gold."
  }
}

variable "kms_key_arn" {
  description = "KMS key that encrypts the lake buckets."
  type        = string
}

variable "access_log_bucket" {
  description = "Bucket that receives the artifacts bucket's access logs."
  type        = string
}

variable "bronze_prefix" {
  description = "Key prefix of the raw files in the bronze bucket."
  type        = string
  default     = "raw/weather"
}

variable "scripts_dir" {
  description = "Directory holding the Glue job scripts (*.py)."
  type        = string
}

variable "schedule" {
  description = "Glue cron expression that starts the daily workflow (UTC). Run it after ingestion."
  type        = string
  default     = "cron(0 2 * * ? *)"
}

variable "schedule_enabled" {
  description = "Start the workflow on its schedule."
  type        = bool
  default     = true
}

variable "glue_version" {
  description = "Glue version of the Spark jobs."
  type        = string
  default     = "5.0"
}

variable "worker_type" {
  description = "Glue worker type."
  type        = string
  default     = "G.1X"

  validation {
    condition     = contains(["G.025X", "G.1X", "G.2X", "G.4X", "G.8X"], var.worker_type)
    error_message = "worker_type must be one of G.025X, G.1X, G.2X, G.4X, G.8X."
  }
}

variable "number_of_workers" {
  description = "Workers per job run (Spark needs at least 2)."
  type        = number
  default     = 2

  validation {
    condition     = var.number_of_workers >= 2
    error_message = "Glue Spark jobs need at least 2 workers."
  }
}

variable "job_timeout_minutes" {
  description = "Minutes before a job run is stopped."
  type        = number
  default     = 30
}

variable "failure_alerts_enabled" {
  description = "Send job and crawler failures to alert_topic_arn."
  type        = bool
  default     = false
}

variable "alert_topic_arn" {
  description = "SNS topic for failure alerts."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Let Terraform delete the artifacts bucket even when it holds objects."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Extra tags."
  type        = map(string)
  default     = {}
}
