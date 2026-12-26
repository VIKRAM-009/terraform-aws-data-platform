# The whole platform for one environment. Environment roots
# (environments/dev, environments/prod) only configure the provider and
# backend and pass their settings here, so dev and prod cannot drift apart
# in structure, only in size and retention.

locals {
  name_prefix = "${var.project}-${var.environment}"
  repo_root   = "${path.module}/../.."

  query_vars = {
    silver_table = module.glue_pipeline.silver_table
    gold_table   = module.glue_pipeline.gold_table
  }

  named_queries = {
    for file in fileset("${path.module}/queries", "*.sql") :
    trimsuffix(file, ".sql") => {
      database    = module.glue_pipeline.databases[startswith(file, "gold_") ? "gold" : "silver"]
      description = trimspace(trimprefix(split("\n", file("${path.module}/queries/${file}"))[0], "--"))
      query       = templatefile("${path.module}/queries/${file}", local.query_vars)
    }
  }
}

module "data_lake" {
  source = "../data_lake"

  name_prefix              = local.name_prefix
  layers                   = var.layers
  kms_deletion_window_days = var.kms_deletion_window_days
  force_destroy            = var.force_destroy
}

module "monitoring" {
  source = "../monitoring"

  name_prefix            = local.name_prefix
  kms_key_arn            = module.data_lake.kms_key_arn
  alert_emails           = var.alert_emails
  monthly_budget_usd     = var.monthly_budget_usd
  lambda_function_name   = module.ingestion.function_name
  dead_letter_queue_name = module.ingestion.dead_letter_queue_name
  glue_job_names         = values(module.glue_pipeline.job_names)
  athena_workgroup       = module.athena.workgroup_name
}

module "ingestion" {
  source = "../ingestion"

  name_prefix         = local.name_prefix
  bucket_name         = module.data_lake.buckets["bronze"].name
  bucket_arn          = module.data_lake.buckets["bronze"].arn
  kms_key_arn         = module.data_lake.kms_key_arn
  cities              = var.cities
  source_dir          = "${local.repo_root}/src/ingest_weather"
  schedule_expression = var.ingest_schedule
  schedule_enabled    = var.schedules_enabled
  log_retention_days  = var.log_retention_days
  alarm_actions       = [module.monitoring.alert_topic_arn]
}

module "glue_pipeline" {
  source = "../glue_pipeline"

  name_prefix            = local.name_prefix
  buckets                = module.data_lake.buckets
  kms_key_arn            = module.data_lake.kms_key_arn
  access_log_bucket      = module.data_lake.access_log_bucket
  scripts_dir            = "${local.repo_root}/src/glue_jobs"
  schedule               = var.glue_schedule
  schedule_enabled       = var.schedules_enabled
  worker_type            = var.glue_worker_type
  number_of_workers      = var.glue_number_of_workers
  failure_alerts_enabled = true
  alert_topic_arn        = module.monitoring.alert_topic_arn
  force_destroy          = var.force_destroy
}

module "athena" {
  source = "../athena"

  name_prefix          = local.name_prefix
  kms_key_arn          = module.data_lake.kms_key_arn
  access_log_bucket    = module.data_lake.access_log_bucket
  bytes_scanned_cutoff = var.athena_bytes_scanned_cutoff
  named_queries        = local.named_queries
  force_destroy        = var.force_destroy
}
