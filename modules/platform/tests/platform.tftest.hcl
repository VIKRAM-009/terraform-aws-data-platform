# Integration test of the whole environment composition, still fully mocked.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-south-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

mock_provider "archive" {}

variables {
  environment = "dev"
  cities = {
    mumbai = { latitude = 19.076, longitude = 72.8777 }
  }
}

run "modules_are_wired_together" {
  command = plan

  assert {
    condition     = output.name_prefix == "weather-dev"
    error_message = "The name prefix must be <project>-<environment>."
  }

  assert {
    condition     = output.buckets == { bronze = "weather-dev-bronze-123456789012", silver = "weather-dev-silver-123456789012", gold = "weather-dev-gold-123456789012" }
    error_message = "The lake buckets must reach the platform outputs."
  }

  assert {
    condition     = output.gold_table == "weather_dev_gold.monthly_city_climate"
    error_message = "The gold table must be exposed."
  }
}

run "saved_queries_are_rendered_for_this_environment" {
  command = plan

  assert {
    condition     = output.saved_queries == tolist(["gold_monthly_climate", "silver_data_freshness", "silver_latest_conditions", "silver_wettest_days"])
    error_message = "Every file in queries/ must become a saved query."
  }

  assert {
    condition = (
      strcontains(module.athena.queries["gold_monthly_climate"].query, "FROM weather_dev_gold.monthly_city_climate") &&
      module.athena.queries["gold_monthly_climate"].database == "weather_dev_gold" &&
      module.athena.queries["silver_wettest_days"].database == "weather_dev_silver"
    )
    error_message = "Queries must be templated with this environment's tables and run in the right database."
  }

  assert {
    condition     = module.athena.queries["silver_wettest_days"].description == "The 20 wettest city-days on record"
    error_message = "A query's first comment line must become its description."
  }
}

run "schedules_follow_one_switch" {
  command = plan

  variables {
    schedules_enabled = false
  }

  assert {
    condition     = module.ingestion.schedule_state == "DISABLED" && module.glue_pipeline.schedule_enabled == false
    error_message = "schedules_enabled = false must pause both ingestion and processing."
  }
}

run "budget_needs_an_email" {
  command = plan

  variables {
    monthly_budget_usd = 10
  }

  assert {
    condition     = module.monitoring.budget_name == null
    error_message = "A budget without anyone to notify must not be created."
  }
}

run "budget_with_email" {
  command = plan

  variables {
    monthly_budget_usd = 10
    alert_emails       = ["data-team@example.com"]
  }

  assert {
    condition     = module.monitoring.budget_name == "weather-dev-monthly"
    error_message = "The budget must be created when someone receives its alerts."
  }
}

run "unknown_environment_is_rejected" {
  command = plan

  variables {
    environment = "qa"
  }

  expect_failures = [var.environment]
}
