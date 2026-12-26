# Query layer: an Athena workgroup with enforced, encrypted results and a
# per-query scan limit, plus a set of saved queries over silver and gold.

data "aws_caller_identity" "current" {}

module "results" {
  source = "../secure_bucket"

  bucket_name            = "${var.name_prefix}-athena-results-${data.aws_caller_identity.current.account_id}"
  kms_key_arn            = var.kms_key_arn
  force_destroy          = var.force_destroy
  access_logging_enabled = true
  access_log_bucket      = var.access_log_bucket
  tags                   = merge(var.tags, { Layer = "athena-results" })

  # Results are disposable: expire them, and drop overwritten versions after a day.
  lifecycle_rules = [{
    id                         = "expire-query-results"
    expiration_days            = var.results_retention_days
    noncurrent_expiration_days = 1
  }]
}

resource "aws_athena_workgroup" "this" {
  name          = var.name_prefix
  description   = "Analytics over the ${var.name_prefix} weather lake"
  state         = "ENABLED"
  force_destroy = var.force_destroy

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.bytes_scanned_cutoff

    engine_version {
      selected_engine_version = "AUTO"
    }

    result_configuration {
      output_location = "s3://${module.results.name}/results/"

      encryption_configuration {
        encryption_option = "SSE_KMS"
        kms_key_arn       = var.kms_key_arn
      }
    }
  }

  tags = var.tags
}

resource "aws_athena_named_query" "this" {
  for_each = var.named_queries

  name        = each.key
  description = each.value.description
  workgroup   = aws_athena_workgroup.this.id
  database    = each.value.database
  query       = each.value.query
}
