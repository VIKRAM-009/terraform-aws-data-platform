variable "region" {
  description = "AWS region to deploy to."
  type        = string
  default     = "ap-south-1"
}

variable "allowed_account_ids" {
  description = "Account ids Terraform may touch; a guard against deploying into the wrong account. Null allows any."
  type        = list(string)
  default     = null
}

variable "project" {
  description = "Short project name used in resource names."
  type        = string
  default     = "weather"
}

variable "repository" {
  description = "Repository that manages these resources (added as a tag)."
  type        = string
  default     = "terraform-aws-data-platform"
}

variable "cities" {
  description = "Cities to collect weather for."
  type = map(object({
    latitude  = number
    longitude = number
  }))
}

variable "alert_emails" {
  description = "E-mail addresses that receive alerts."
  type        = list(string)
  default     = []
}

variable "monthly_budget_usd" {
  description = "Monthly AWS cost budget in USD, or null for none."
  type        = number
  default     = null
}

variable "schedules_enabled" {
  description = "Run ingestion and processing on their daily schedules."
  type        = bool
  default     = false
}
