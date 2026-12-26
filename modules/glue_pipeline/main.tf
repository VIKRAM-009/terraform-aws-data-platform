# Processing: a Glue workflow that runs every night.
#
#   scheduled trigger ──► bronze_to_silver job ──► silver_to_gold job (MERGE into Iceberg)
#                    └──► bronze crawler       └──► silver crawler
#
# The jobs read and write S3 paths directly; the crawlers keep the Glue
# catalog in step so Athena can query bronze and silver. Gold is an Iceberg
# table defined here in Terraform.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # Glue and Athena prefer underscores in database names.
  db_prefix = replace(var.name_prefix, "-", "_")

  bronze_path = "s3://${var.buckets.bronze.name}/${var.bronze_prefix}/"
  silver_path = "s3://${var.buckets.silver.name}/weather_hourly/"
  gold_path   = "s3://${var.buckets.gold.name}/"

  gold_table = "monthly_city_climate"

  jobs = {
    bronze_to_silver = {
      description = "Flattens raw hourly weather into deduplicated, partitioned Parquet"
      arguments = {
        "--source_path" = local.bronze_path
        "--target_path" = local.silver_path
      }
    }
    silver_to_gold = {
      description = "Merges monthly climate statistics into the gold Iceberg table"
      arguments = {
        "--datalake-formats" = "iceberg"
        "--source_path"      = local.silver_path
        "--warehouse_path"   = local.gold_path
        "--gold_database"    = aws_glue_catalog_database.layer["gold"].name
        "--gold_table"       = local.gold_table
      }
    }
  }

  crawlers = {
    bronze = local.bronze_path
    silver = local.silver_path
  }
}

# --- Job scripts --------------------------------------------------------------

module "artifacts" {
  source = "../secure_bucket"

  bucket_name            = "${var.name_prefix}-glue-artifacts-${local.account_id}"
  kms_key_arn            = var.kms_key_arn
  force_destroy          = var.force_destroy
  access_logging_enabled = true
  access_log_bucket      = var.access_log_bucket
  tags                   = merge(var.tags, { Layer = "artifacts" })

  lifecycle_rules = [
    { id = "expire-temp-files", prefix = "tmp/", expiration_days = 7 },
    { id = "expire-old-script-versions", noncurrent_expiration_days = 30 },
  ]
}

resource "aws_s3_object" "script" {
  for_each = fileset(var.scripts_dir, "*.py")

  bucket      = module.artifacts.name
  key         = "jobs/${each.value}"
  source      = "${var.scripts_dir}/${each.value}"
  source_hash = filemd5("${var.scripts_dir}/${each.value}")
  tags        = var.tags
}

# --- Catalog ------------------------------------------------------------------

resource "aws_glue_catalog_database" "layer" {
  for_each = toset(["bronze", "silver", "gold"])

  name         = "${local.db_prefix}_${each.key}"
  description  = "${title(each.key)} layer of the ${var.name_prefix} weather lake"
  location_uri = "s3://${var.buckets[each.key].name}/"
  tags         = var.tags
}

resource "aws_glue_catalog_table" "gold" {
  name          = local.gold_table
  database_name = aws_glue_catalog_database.layer["gold"].name
  description   = "Monthly climate per city; refreshed by MERGE from the silver_to_gold job"
  table_type    = "EXTERNAL_TABLE"

  open_table_format_input {
    iceberg_input {
      metadata_operation = "CREATE"
      version            = "2"
    }
  }

  storage_descriptor {
    location = "${local.gold_path}${local.gold_table}"

    columns {
      name = "city"
      type = "string"
    }
    columns {
      name = "month"
      type = "date"
    }
    columns {
      name = "avg_temperature_c"
      type = "double"
    }
    columns {
      name = "min_temperature_c"
      type = "double"
    }
    columns {
      name = "max_temperature_c"
      type = "double"
    }
    columns {
      name = "total_precipitation_mm"
      type = "double"
    }
    columns {
      name = "avg_relative_humidity_pct"
      type = "double"
    }
    columns {
      name = "max_wind_speed_kmh"
      type = "double"
    }
    columns {
      name = "hours_observed"
      type = "bigint"
    }
    columns {
      name = "updated_at"
      type = "timestamp"
    }
  }
}

# --- IAM ----------------------------------------------------------------------

data "aws_iam_policy_document" "glue_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["glue.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "glue" {
  name               = "${var.name_prefix}-glue"
  assume_role_policy = data.aws_iam_policy_document.glue_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "glue_service" {
  role       = aws_iam_role.glue.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSGlueServiceRole"
}

data "aws_iam_policy_document" "glue" {
  statement {
    sid       = "ListLake"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [for layer in ["bronze", "silver", "gold"] : var.buckets[layer].arn]
  }

  statement {
    sid       = "ReadBronze"
    actions   = ["s3:GetObject"]
    resources = ["${var.buckets.bronze.arn}/*"]
  }

  statement {
    sid       = "ReadWriteSilverAndGold"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${var.buckets.silver.arn}/*", "${var.buckets.gold.arn}/*"]
  }

  statement {
    sid       = "UseArtifacts"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
    resources = [module.artifacts.arn, "${module.artifacts.arn}/*"]
  }

  statement {
    sid       = "UseLakeKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "glue" {
  name   = "lake-access"
  role   = aws_iam_role.glue.id
  policy = data.aws_iam_policy_document.glue.json
}

resource "aws_glue_security_configuration" "this" {
  name = "${var.name_prefix}-glue"

  encryption_configuration {
    s3_encryption {
      s3_encryption_mode = "SSE-KMS"
      kms_key_arn        = var.kms_key_arn
    }

    cloudwatch_encryption {
      cloudwatch_encryption_mode = "DISABLED"
    }

    job_bookmarks_encryption {
      job_bookmarks_encryption_mode = "DISABLED"
    }
  }
}

# --- Crawlers -----------------------------------------------------------------

resource "aws_glue_crawler" "layer" {
  for_each = local.crawlers

  name                   = "${var.name_prefix}-${each.key}"
  description            = "Catalogs the ${each.key} layer"
  role                   = aws_iam_role.glue.arn
  database_name          = aws_glue_catalog_database.layer[each.key].name
  security_configuration = aws_glue_security_configuration.this.name

  s3_target {
    path = each.value
  }

  schema_change_policy {
    update_behavior = "UPDATE_IN_DATABASE"
    delete_behavior = "LOG"
  }

  configuration = jsonencode({
    Version  = 1.0
    Grouping = { TableGroupingPolicy = "CombineCompatibleSchemas" }
    CrawlerOutput = {
      Partitions = { AddOrUpdateBehavior = "InheritFromTable" }
    }
  })

  tags = var.tags
}

# --- Jobs ---------------------------------------------------------------------

resource "aws_glue_job" "this" {
  for_each = local.jobs

  name                   = "${var.name_prefix}-${replace(each.key, "_", "-")}"
  description            = each.value.description
  role_arn               = aws_iam_role.glue.arn
  glue_version           = var.glue_version
  worker_type            = var.worker_type
  number_of_workers      = var.number_of_workers
  timeout                = var.job_timeout_minutes
  max_retries            = 1
  security_configuration = aws_glue_security_configuration.this.name

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${module.artifacts.name}/jobs/${each.key}.py"
  }

  execution_property {
    max_concurrent_runs = 1
  }

  default_arguments = merge({
    "--job-language"                     = "python"
    "--enable-metrics"                   = "true"
    "--enable-observability-metrics"     = "true"
    "--enable-continuous-cloudwatch-log" = "true"
    "--TempDir"                          = "s3://${module.artifacts.name}/tmp/"
  }, each.value.arguments)

  tags = var.tags

  depends_on = [aws_s3_object.script]

  lifecycle {
    precondition {
      condition     = fileexists("${var.scripts_dir}/${each.key}.py")
      error_message = "Glue job ${each.key} has no script at ${var.scripts_dir}/${each.key}.py."
    }
  }
}

# --- Workflow -----------------------------------------------------------------

resource "aws_glue_workflow" "daily" {
  name                = "${var.name_prefix}-daily"
  description         = "Bronze -> silver -> gold, once a day"
  max_concurrent_runs = 1
  tags                = var.tags
}

resource "aws_glue_trigger" "start" {
  name          = "${var.name_prefix}-start-daily"
  workflow_name = aws_glue_workflow.daily.name
  type          = "SCHEDULED"
  schedule      = var.schedule
  enabled       = var.schedule_enabled

  actions {
    job_name = aws_glue_job.this["bronze_to_silver"].name
  }

  actions {
    crawler_name = aws_glue_crawler.layer["bronze"].name
  }

  tags = var.tags
}

resource "aws_glue_trigger" "after_silver" {
  name              = "${var.name_prefix}-after-silver"
  workflow_name     = aws_glue_workflow.daily.name
  type              = "CONDITIONAL"
  start_on_creation = true

  predicate {
    conditions {
      job_name = aws_glue_job.this["bronze_to_silver"].name
      state    = "SUCCEEDED"
    }
  }

  actions {
    job_name = aws_glue_job.this["silver_to_gold"].name
  }

  actions {
    crawler_name = aws_glue_crawler.layer["silver"].name
  }

  tags = var.tags
}

# --- Failure alerts -----------------------------------------------------------

locals {
  failure_event_patterns = {
    jobs = jsonencode({
      source        = ["aws.glue"]
      "detail-type" = ["Glue Job State Change"]
      detail = {
        jobName = [for job in aws_glue_job.this : job.name]
        state   = ["FAILED", "TIMEOUT", "ERROR"]
      }
    })
    crawlers = jsonencode({
      source        = ["aws.glue"]
      "detail-type" = ["Glue Crawler State Change"]
      detail = {
        crawlerName = [for crawler in aws_glue_crawler.layer : crawler.name]
        state       = ["Failed"]
      }
    })
  }
}

resource "aws_cloudwatch_event_rule" "glue_failures" {
  for_each = { for kind, pattern in local.failure_event_patterns : kind => pattern if var.failure_alerts_enabled }

  name          = "${var.name_prefix}-glue-${each.key}-failed"
  description   = "A Glue ${trimsuffix(each.key, "s")} of ${var.name_prefix} failed"
  event_pattern = each.value
  tags          = var.tags
}

resource "aws_cloudwatch_event_target" "glue_failures" {
  for_each = aws_cloudwatch_event_rule.glue_failures

  rule = each.value.name
  arn  = var.alert_topic_arn

  lifecycle {
    precondition {
      condition     = var.alert_topic_arn != null
      error_message = "alert_topic_arn must be set when failure_alerts_enabled is true."
    }
  }
}
