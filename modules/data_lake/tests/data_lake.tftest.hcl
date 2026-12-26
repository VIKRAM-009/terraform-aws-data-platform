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
  name_prefix = "weather-dev"
}

run "one_bucket_per_layer_plus_logs" {
  command = plan

  assert {
    condition     = toset(keys(module.layer)) == toset(["bronze", "silver", "gold"])
    error_message = "The default lake must have bronze, silver and gold."
  }

  assert {
    condition     = output.buckets["bronze"].name == "weather-dev-bronze-123456789012"
    error_message = "Layer buckets must be named <prefix>-<layer>-<account>."
  }

  assert {
    condition     = output.access_log_bucket == "weather-dev-access-logs-123456789012"
    error_message = "The access log bucket name is wrong."
  }
}

run "key_rotates_and_alias_follows_prefix" {
  command = plan

  assert {
    condition     = aws_kms_key.lake.enable_key_rotation && aws_kms_key.lake.deletion_window_in_days == 30
    error_message = "The lake key must rotate and use the default 30-day deletion window."
  }

  assert {
    condition     = aws_kms_alias.lake.name == "alias/weather-dev-lake"
    error_message = "The key alias must follow the name prefix."
  }

  assert {
    condition = contains(
      flatten([for s in data.aws_iam_policy_document.kms.statement : flatten([for p in s.principals : p.identifiers])]),
      "events.amazonaws.com"
    )
    error_message = "EventBridge must be allowed to use the key, or encrypted alerts cannot be published."
  }
}

run "custom_layers_and_retention" {
  command = plan

  variables {
    layers = {
      bronze  = { expiration_days = 30 }
      silver  = {}
      gold    = {}
      sandbox = { expiration_days = 7 }
    }
    kms_deletion_window_days = 7
  }

  assert {
    condition     = length(module.layer) == 4 && output.buckets["sandbox"].name == "weather-dev-sandbox-123456789012"
    error_message = "Extra layers must get their own bucket."
  }
}

run "missing_required_layer_is_rejected" {
  command = plan

  variables {
    layers = { bronze = {}, silver = {} }
  }

  expect_failures = [var.layers]
}

run "bad_prefix_is_rejected" {
  command = plan

  variables {
    name_prefix = "Weather_Dev"
  }

  expect_failures = [var.name_prefix]
}

run "kms_window_out_of_range_is_rejected" {
  command = plan

  variables {
    kms_deletion_window_days = 3
  }

  expect_failures = [var.kms_deletion_window_days]
}
