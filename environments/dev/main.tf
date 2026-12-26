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
  environment = "dev"
}

module "platform" {
  source = "../../modules/platform"

  project            = var.project
  environment        = local.environment
  cities             = var.cities
  alert_emails       = var.alert_emails
  monthly_budget_usd = var.monthly_budget_usd
  schedules_enabled  = var.schedules_enabled

  # Dev is cheap and disposable: short retention, smallest Glue workers,
  # and buckets that `terraform destroy` may empty.
  layers = {
    bronze = { expiration_days = 30, noncurrent_expiration_days = 7 }
    silver = { expiration_days = 90, noncurrent_expiration_days = 7 }
    gold   = { noncurrent_expiration_days = 7 }
  }
  glue_worker_type            = "G.1X"
  glue_number_of_workers      = 2
  log_retention_days          = 7
  athena_bytes_scanned_cutoff = 1073741824 # 1 GiB
  kms_deletion_window_days    = 7
  force_destroy               = true
}

check "alerting" {
  assert {
    condition     = length(var.alert_emails) > 0
    error_message = "No alert_emails configured: pipeline failures will only show up in CloudWatch."
  }
}
