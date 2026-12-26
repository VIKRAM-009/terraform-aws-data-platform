# Unit tests for the hardened bucket. Mocked provider: no AWS account needed.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  bucket_name = "acme-dev-bronze-123456789012"
}

run "baseline_is_private_versioned_and_sse_s3" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this.block_public_acls,
      aws_s3_bucket_public_access_block.this.block_public_policy,
      aws_s3_bucket_public_access_block.this.ignore_public_acls,
      aws_s3_bucket_public_access_block.this.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be on."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_ownership_controls.this.rule : r.object_ownership]) == "BucketOwnerEnforced"
    error_message = "ACLs must be disabled (BucketOwnerEnforced)."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_server_side_encryption_configuration.this.rule : r.apply_server_side_encryption_by_default[0].sse_algorithm]) == "AES256"
    error_message = "Without a KMS key the bucket must default to SSE-S3."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this[0].versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be on by default."
  }

  assert {
    condition     = length(aws_s3_bucket_logging.this) == 0 && length(aws_s3_bucket_lifecycle_configuration.this) == 0
    error_message = "Logging and lifecycle are opt-in."
  }

  assert {
    condition     = data.aws_iam_policy_document.this.statement[0].sid == "DenyInsecureTransport" && length(data.aws_iam_policy_document.this.statement) == 1
    error_message = "The bucket policy must deny non-TLS access and nothing more by default."
  }
}

run "kms_key_switches_to_sse_kms_with_bucket_key" {
  command = plan

  variables {
    kms_key_arn = "arn:aws:kms:ap-south-1:123456789012:key/1111-2222"
  }

  assert {
    condition = one([
      for r in aws_s3_bucket_server_side_encryption_configuration.this.rule :
      r.apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms" && r.bucket_key_enabled
    ])
    error_message = "A KMS key must select aws:kms with S3 Bucket Keys enabled."
  }
}

run "lifecycle_rules_render_only_given_actions" {
  command = plan

  variables {
    lifecycle_rules = [
      { id = "raw", prefix = "raw/", transition_to_ia_days = 30, expiration_days = 365 },
      { id = "old-versions", noncurrent_expiration_days = 14 },
    ]
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this[0].rule) == 2
    error_message = "Each lifecycle rule must render."
  }

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].transition) == 1 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].expiration[0].days == 365 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].filter[0].prefix == "raw/"
    )
    error_message = "The first rule must transition and expire objects under raw/."
  }

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[1].transition) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[1].expiration) == 0 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_expiration[0].noncurrent_days == 14
    )
    error_message = "The second rule must only expire noncurrent versions."
  }
}

run "log_bucket_accepts_delivery_from_named_sources_only" {
  command = plan

  variables {
    log_source_bucket_names = ["acme-dev-silver-123456789012"]
  }

  assert {
    condition = (
      data.aws_iam_policy_document.this.statement[1].sid == "AllowServerAccessLogDelivery" &&
      contains(
        flatten([for c in data.aws_iam_policy_document.this.statement[1].condition : c.values if c.variable == "aws:SourceArn"]),
        "arn:aws:s3:::acme-dev-silver-123456789012"
      )
    )
    error_message = "Log delivery must be limited to the listed source buckets."
  }
}

run "access_logging_targets_prefix_per_bucket" {
  command = plan

  variables {
    access_logging_enabled = true
    access_log_bucket      = "acme-dev-access-logs-123456789012"
    versioning_enabled     = false
  }

  assert {
    condition     = aws_s3_bucket_logging.this[0].target_prefix == "acme-dev-bronze-123456789012/"
    error_message = "Access logs must land under a prefix named after the bucket."
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.this) == 0
    error_message = "Versioning must be skippable."
  }
}

run "logging_without_target_bucket_fails" {
  command = plan

  variables {
    access_logging_enabled = true
  }

  expect_failures = [aws_s3_bucket_logging.this]
}

run "invalid_bucket_name_is_rejected" {
  command = plan

  variables {
    bucket_name = "Not_A_Valid_Bucket"
  }

  expect_failures = [var.bucket_name]
}

run "standard_ia_before_30_days_is_rejected" {
  command = plan

  variables {
    lifecycle_rules = [{ id = "too-early", transition_to_ia_days = 7 }]
  }

  expect_failures = [var.lifecycle_rules]
}
