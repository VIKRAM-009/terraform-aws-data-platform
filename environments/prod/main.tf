provider "aws" {
  region              = var.region
  allowed_account_ids = var.allowed_account_ids

  default_tags {
    tags = {
      Project     = var.project
      Environment = local.environment
      ManagedBy   = "terraform"
      Repository  = var.repository
    }
  }
}

locals {
  environment = "prod"
}

module "platform" {
  source = "../../modules/platform"

  project            = var.project
  environment        = local.environment
  cities             = var.cities
  alert_emails       = var.alert_emails
  monthly_budget_usd = var.monthly_budget_usd
  schedules_enabled  = var.schedules_enabled

  # Prod keeps history: raw data moves to infrequent access and is kept two
  # years, curated layers are kept indefinitely, and buckets refuse to be
  # destroyed while they hold data.
  layers = {
    bronze = { transition_to_ia_days = 30, expiration_days = 730, noncurrent_expiration_days = 30 }
    silver = { transition_to_ia_days = 90, noncurrent_expiration_days = 30 }
    gold   = { noncurrent_expiration_days = 90 }
  }
  glue_worker_type            = "G.1X"
  glue_number_of_workers      = 4
  log_retention_days          = 90
  athena_bytes_scanned_cutoff = 10737418240 # 10 GiB
  kms_deletion_window_days    = 30
  force_destroy               = false
}

check "alerting" {
  assert {
    condition     = length(var.alert_emails) > 0
    error_message = "No alert_emails configured: pipeline failures will only show up in CloudWatch."
  }
}

check "budget" {
  assert {
    condition     = var.monthly_budget_usd != null
    error_message = "Production has no cost budget; set monthly_budget_usd."
  }
}
