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
  name_prefix       = "weather-dev"
  kms_key_arn       = "arn:aws:kms:ap-south-1:123456789012:key/1111-2222"
  access_log_bucket = "weather-dev-access-logs-123456789012"
  scripts_dir       = "../../src/glue_jobs"
  buckets = {
    bronze = { name = "weather-dev-bronze-123456789012", arn = "arn:aws:s3:::weather-dev-bronze-123456789012" }
    silver = { name = "weather-dev-silver-123456789012", arn = "arn:aws:s3:::weather-dev-silver-123456789012" }
    gold   = { name = "weather-dev-gold-123456789012", arn = "arn:aws:s3:::weather-dev-gold-123456789012" }
  }
}

run "catalog_uses_underscored_database_names" {
  command = plan

  assert {
    condition     = output.databases == { bronze = "weather_dev_bronze", silver = "weather_dev_silver", gold = "weather_dev_gold" }
    error_message = "Database names must replace hyphens with underscores."
  }

  assert {
    condition     = output.gold_table == "weather_dev_gold.monthly_city_climate"
    error_message = "The gold table must live in the gold database."
  }

  assert {
    condition = (
      aws_glue_catalog_table.gold.open_table_format_input[0].iceberg_input[0].metadata_operation == "CREATE" &&
      aws_glue_catalog_table.gold.storage_descriptor[0].location == "s3://weather-dev-gold-123456789012/monthly_city_climate"
    )
    error_message = "The gold table must be an Iceberg table in the gold bucket."
  }
}

run "every_script_is_uploaded_and_wired_to_a_job" {
  command = plan

  assert {
    condition     = toset(keys(aws_s3_object.script)) == toset(["bronze_to_silver.py", "silver_to_gold.py"])
    error_message = "Both job scripts must be uploaded."
  }

  assert {
    condition     = aws_glue_job.this["silver_to_gold"].command[0].script_location == "s3://weather-dev-glue-artifacts-123456789012/jobs/silver_to_gold.py"
    error_message = "Jobs must point at their uploaded script."
  }

  assert {
    condition = (
      aws_glue_job.this["silver_to_gold"].default_arguments["--datalake-formats"] == "iceberg" &&
      aws_glue_job.this["bronze_to_silver"].default_arguments["--source_path"] == "s3://weather-dev-bronze-123456789012/raw/weather/" &&
      aws_glue_job.this["bronze_to_silver"].default_arguments["--target_path"] == aws_glue_job.this["silver_to_gold"].default_arguments["--source_path"]
    )
    error_message = "Silver must be the output of one job and the input of the next, and the gold job needs Iceberg."
  }

  assert {
    condition     = alltrue([for job in aws_glue_job.this : job.execution_property[0].max_concurrent_runs == 1])
    error_message = "Jobs must not overlap with themselves."
  }
}

run "workflow_chains_silver_after_bronze" {
  command = plan

  assert {
    condition = (
      aws_glue_trigger.start.type == "SCHEDULED" &&
      aws_glue_trigger.after_silver.type == "CONDITIONAL" &&
      aws_glue_trigger.after_silver.predicate[0].conditions[0].job_name == "weather-dev-bronze-to-silver" &&
      aws_glue_trigger.after_silver.predicate[0].conditions[0].state == "SUCCEEDED"
    )
    error_message = "The gold job must only start after bronze_to_silver succeeds."
  }

  assert {
    condition     = [for a in aws_glue_trigger.after_silver.actions : coalesce(a.job_name, a.crawler_name)] == ["weather-dev-silver-to-gold", "weather-dev-silver"]
    error_message = "After silver, the gold job and the silver crawler must run."
  }
}

run "glue_role_cannot_write_bronze" {
  command = plan

  assert {
    condition = (
      one([for s in data.aws_iam_policy_document.glue.statement : s.actions if s.sid == "ReadBronze"]) == toset(["s3:GetObject"]) &&
      !contains(
        one([for s in data.aws_iam_policy_document.glue.statement : s.resources if s.sid == "ReadWriteSilverAndGold"]),
        "arn:aws:s3:::weather-dev-bronze-123456789012/*"
      )
    )
    error_message = "Bronze is immutable for Glue: only the ingestion function writes it."
  }
}

run "no_failure_rules_unless_enabled" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_event_rule.glue_failures) == 0
    error_message = "Failure alerts are opt-in."
  }
}

run "failure_rules_cover_jobs_and_crawlers" {
  command = plan

  variables {
    failure_alerts_enabled = true
    alert_topic_arn        = "arn:aws:sns:ap-south-1:123456789012:alerts"
  }

  assert {
    condition = (
      jsondecode(aws_cloudwatch_event_rule.glue_failures["jobs"].event_pattern).detail.state == ["FAILED", "TIMEOUT", "ERROR"] &&
      length(jsondecode(aws_cloudwatch_event_rule.glue_failures["crawlers"].event_pattern).detail.crawlerName) == 2
    )
    error_message = "Rules must match failed jobs and both crawlers."
  }
}

run "alerts_without_topic_fail" {
  command = plan

  variables {
    failure_alerts_enabled = true
  }

  expect_failures = [aws_cloudwatch_event_target.glue_failures]
}

run "single_worker_is_rejected" {
  command = plan

  variables {
    number_of_workers = 1
  }

  expect_failures = [var.number_of_workers]
}
