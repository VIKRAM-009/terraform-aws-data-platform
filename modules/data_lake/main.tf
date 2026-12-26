# The storage layer: one customer-managed KMS key, one bucket per lake layer
# (bronze / silver / gold) and a bucket for their access logs.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Account id keeps the names globally unique without random suffixes,
  # so they stay stable and predictable across applies.
  layer_bucket_names = { for layer in keys(var.layers) : layer => "${var.name_prefix}-${layer}-${local.account_id}" }
  log_bucket_name    = "${var.name_prefix}-access-logs-${local.account_id}"
}

# --- Encryption ---------------------------------------------------------------

data "aws_iam_policy_document" "kms" {
  statement {
    sid       = "EnableIamPolicies"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${local.account_id}:root"]
    }
  }

  # The alert topic is encrypted with this key, so the services that publish
  # to it (EventBridge rules and CloudWatch alarms) must be able to use it.
  statement {
    sid       = "AllowAlertPublishers"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "cloudwatch.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_kms_key" "lake" {
  description             = "Encrypts the ${var.name_prefix} data lake and alert topic"
  deletion_window_in_days = var.kms_deletion_window_days
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.kms.json
  tags                    = var.tags
}

resource "aws_kms_alias" "lake" {
  name          = "alias/${var.name_prefix}-lake"
  target_key_id = aws_kms_key.lake.key_id
}

# --- Buckets ------------------------------------------------------------------

module "access_logs" {
  source = "../secure_bucket"

  bucket_name             = local.log_bucket_name
  force_destroy           = var.force_destroy
  log_source_bucket_names = values(local.layer_bucket_names)
  tags                    = merge(var.tags, { Layer = "logs" })

  # S3 server access logging only supports SSE-S3 on the target bucket.
  kms_key_arn = null

  lifecycle_rules = [{
    id                         = "expire-access-logs"
    expiration_days            = var.access_log_retention_days
    noncurrent_expiration_days = 7
  }]
}

module "layer" {
  source   = "../secure_bucket"
  for_each = var.layers

  bucket_name            = local.layer_bucket_names[each.key]
  kms_key_arn            = aws_kms_key.lake.arn
  force_destroy          = var.force_destroy
  access_logging_enabled = true
  access_log_bucket      = module.access_logs.name
  tags                   = merge(var.tags, { Layer = each.key })

  lifecycle_rules = [{
    id                         = "${each.key}-retention"
    transition_to_ia_days      = each.value.transition_to_ia_days
    expiration_days            = each.value.expiration_days
    noncurrent_expiration_days = each.value.noncurrent_expiration_days
  }]
}
