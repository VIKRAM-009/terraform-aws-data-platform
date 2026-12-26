mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

mock_provider "archive" {}

variables {
  name_prefix = "weather-dev"
  bucket_name = "weather-dev-bronze-123456789012"
  bucket_arn  = "arn:aws:s3:::weather-dev-bronze-123456789012"
  kms_key_arn = "arn:aws:kms:ap-south-1:123456789012:key/1111-2222"
  source_dir  = "../../src/ingest_weather"
  cities = {
    mumbai = { latitude = 19.076, longitude = 72.8777 }
    london = { latitude = 51.5072, longitude = -0.1276 }
  }
}

run "function_is_configured_from_variables" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.function_name == "weather-dev-ingest-weather"
    error_message = "Function name must follow the prefix."
  }

  assert {
    condition     = aws_lambda_function.this.runtime == "python3.13" && aws_lambda_function.this.architectures == tolist(["arm64"])
    error_message = "The function must run Python 3.13 on arm64."
  }

  assert {
    condition = (
      jsondecode(aws_lambda_function.this.environment[0].variables["CITIES"]).london.latitude == 51.5072 &&
      aws_lambda_function.this.environment[0].variables["S3_PREFIX"] == "raw/weather" &&
      aws_lambda_function.this.environment[0].variables["BUCKET_NAME"] == var.bucket_name
    )
    error_message = "Cities, prefix and bucket must reach the function as environment variables."
  }

  assert {
    condition     = aws_lambda_function.this.logging_config[0].log_format == "JSON"
    error_message = "The function must log structured JSON."
  }
}

run "role_can_only_write_raw_prefix" {
  command = plan

  assert {
    condition = one([
      for s in data.aws_iam_policy_document.lambda.statement : s.resources if s.sid == "WriteRawFiles"
    ]) == toset(["arn:aws:s3:::weather-dev-bronze-123456789012/raw/weather/*"])
    error_message = "S3 write access must be limited to the raw prefix."
  }

  assert {
    condition = alltrue(flatten([
      for s in data.aws_iam_policy_document.lambda.statement : [for a in s.actions : !strcontains(a, "*")]
    ]))
    error_message = "The function's policy must not use wildcard actions."
  }
}

run "failures_go_to_the_dead_letter_queue" {
  command = plan

  assert {
    condition     = aws_lambda_function_event_invoke_config.this.maximum_retry_attempts == 2
    error_message = "Async invocations must retry twice before giving up."
  }

  assert {
    condition     = aws_scheduler_schedule.daily.target[0].retry_policy[0].maximum_retry_attempts == 3
    error_message = "The scheduler must retry delivery."
  }

  assert {
    condition     = aws_sqs_queue.dlq.message_retention_seconds == 1209600 && aws_sqs_queue.dlq.sqs_managed_sse_enabled
    error_message = "The DLQ must keep messages 14 days, encrypted."
  }
}

run "schedule_can_be_disabled" {
  command = plan

  variables {
    schedule_enabled = false
  }

  assert {
    condition     = aws_scheduler_schedule.daily.state == "DISABLED"
    error_message = "schedule_enabled = false must disable the schedule."
  }
}

run "alarms_notify_given_actions" {
  command = plan

  variables {
    alarm_actions = ["arn:aws:sns:ap-south-1:123456789012:alerts"]
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.errors.alarm_actions == toset(["arn:aws:sns:ap-south-1:123456789012:alerts"]) &&
      aws_cloudwatch_metric_alarm.dead_letters.alarm_actions == toset(["arn:aws:sns:ap-south-1:123456789012:alerts"])
    )
    error_message = "Both alarms must notify the alarm actions."
  }
}

run "invalid_coordinates_are_rejected" {
  command = plan

  variables {
    cities = { nowhere = { latitude = 123, longitude = 0 } }
  }

  expect_failures = [var.cities]
}

run "invalid_city_id_is_rejected" {
  command = plan

  variables {
    cities = { "New York" = { latitude = 40.7, longitude = -74 } }
  }

  expect_failures = [var.cities]
}

run "unsupported_log_retention_is_rejected" {
  command = plan

  variables {
    log_retention_days = 10
  }

  expect_failures = [var.log_retention_days]
}
