output "databases" {
  description = "Glue database name per layer."
  value       = { for layer, db in aws_glue_catalog_database.layer : layer => db.name }
}

output "gold_table" {
  description = "Fully qualified name of the gold Iceberg table."
  value       = "${aws_glue_catalog_database.layer["gold"].name}.${aws_glue_catalog_table.gold.name}"
}

output "silver_table" {
  description = "Table the silver crawler creates."
  value       = "${aws_glue_catalog_database.layer["silver"].name}.weather_hourly"
}

output "job_names" {
  description = "Glue job names."
  value       = { for key, job in aws_glue_job.this : key => job.name }
}

output "crawler_names" {
  description = "Glue crawler names per layer."
  value       = { for layer, crawler in aws_glue_crawler.layer : layer => crawler.name }
}

output "workflow_name" {
  description = "Name of the daily Glue workflow."
  value       = aws_glue_workflow.daily.name
}

output "artifacts_bucket" {
  description = "Bucket that holds the Glue job scripts."
  value       = module.artifacts.name
}

output "schedule_enabled" {
  description = "Whether the daily workflow trigger is enabled."
  value       = aws_glue_trigger.start.enabled
}
