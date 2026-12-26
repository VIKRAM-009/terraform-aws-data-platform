variable "name_prefix" {
  description = "Prefix for every resource name, e.g. weather-dev."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key that encrypts the alert topic. Its policy must let EventBridge and CloudWatch use it."
  type        = string
}

variable "alert_emails" {
  description = "E-mail addresses subscribed to alerts. Each address must confirm the subscription e-mail from AWS."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "Every alert_emails entry must be an e-mail address."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget for the account in USD; e-mails go out at 80% forecast and 100% actual. Null skips the budget."
  type        = number
  default     = null

  validation {
    condition     = var.monthly_budget_usd == null || try(var.monthly_budget_usd > 0, false)
    error_message = "monthly_budget_usd must be a positive number or null."
  }
}

variable "lambda_function_name" {
  description = "Ingestion function shown on the dashboard."
  type        = string
}

variable "dead_letter_queue_name" {
  description = "Dead-letter queue shown on the dashboard."
  type        = string
}

variable "glue_job_names" {
  description = "Glue jobs shown on the dashboard."
  type        = list(string)
}

variable "athena_workgroup" {
  description = "Athena workgroup shown on the dashboard."
  type        = string
}

variable "tags" {
  description = "Extra tags."
  type        = map(string)
  default     = {}
}
