variable "name_prefix" {
  description = "Prefix for every resource name, e.g. weather-dev."
  type        = string
}

variable "bucket_name" {
  description = "Bronze bucket the function writes to."
  type        = string
}

variable "bucket_arn" {
  description = "ARN of the bronze bucket."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key that encrypts the bronze bucket."
  type        = string
}

variable "s3_prefix" {
  description = "Key prefix for the raw files, without leading or trailing slash."
  type        = string
  default     = "raw/weather"

  validation {
    condition     = can(regex("^[a-z0-9_-]+(/[a-z0-9_-]+)*$", var.s3_prefix))
    error_message = "s3_prefix must look like raw/weather: no leading or trailing slash."
  }
}

variable "cities" {
  description = "Cities to collect, keyed by a lowercase id (used in S3 keys)."
  type = map(object({
    latitude  = number
    longitude = number
  }))

  validation {
    condition     = length(var.cities) > 0
    error_message = "Configure at least one city."
  }

  validation {
    condition     = alltrue([for id in keys(var.cities) : can(regex("^[a-z][a-z0-9_]*$", id))])
    error_message = "City ids must be lowercase letters, digits and underscores, starting with a letter."
  }

  validation {
    condition = alltrue([
      for c in values(var.cities) : c.latitude >= -90 && c.latitude <= 90 && c.longitude >= -180 && c.longitude <= 180
    ])
    error_message = "Latitude must be within -90..90 and longitude within -180..180."
  }
}

variable "source_dir" {
  description = "Directory holding the function's Python source."
  type        = string
}

variable "schedule_expression" {
  description = "EventBridge Scheduler expression for the daily run."
  type        = string
  default     = "cron(15 1 * * ? *)"
}

variable "schedule_timezone" {
  description = "Time zone of schedule_expression."
  type        = string
  default     = "UTC"
}

variable "schedule_enabled" {
  description = "Run the function on its schedule. When false the schedule exists but is disabled."
  type        = bool
  default     = true
}

variable "memory_size" {
  description = "Function memory in MB."
  type        = number
  default     = 256
}

variable "timeout_seconds" {
  description = "Function timeout in seconds."
  type        = number
  default     = 120

  validation {
    condition     = var.timeout_seconds >= 10 && var.timeout_seconds <= 900
    error_message = "timeout_seconds must be between 10 and 900."
  }
}

variable "log_retention_days" {
  description = "Days to keep the function's logs."
  type        = number
  default     = 30

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be one of the values CloudWatch Logs accepts (1, 3, 5, 7, 14, 30, 60, 90, ...)."
  }
}

variable "alarm_actions" {
  description = "ARNs notified when an alarm fires (e.g. an SNS topic)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Extra tags."
  type        = map(string)
  default     = {}
}
