output "name_prefix" {
  description = "Prefix shared by every resource of this environment."
  value       = local.name_prefix
}

output "buckets" {
  description = "Lake buckets per layer."
  value       = { for layer, b in module.data_lake.buckets : layer => b.name }
}

output "kms_key_alias" {
  description = "Alias of the lake's KMS key."
  value       = module.data_lake.kms_key_alias
}

output "ingest_function" {
  description = "Name of the ingestion Lambda function."
  value       = module.ingestion.function_name
}

output "dead_letter_queue_url" {
  description = "URL of the ingestion dead-letter queue."
  value       = module.ingestion.dead_letter_queue_url
}

output "glue_workflow" {
  description = "Name of the daily Glue workflow."
  value       = module.glue_pipeline.workflow_name
}

output "glue_databases" {
  description = "Glue database per layer."
  value       = module.glue_pipeline.databases
}

output "gold_table" {
  description = "The gold Iceberg table."
  value       = module.glue_pipeline.gold_table
}

output "athena_workgroup" {
  description = "Athena workgroup to run queries in."
  value       = module.athena.workgroup_name
}

output "saved_queries" {
  description = "Names of the saved Athena queries."
  value       = sort(keys(module.athena.named_query_ids))
}

output "alert_topic_arn" {
  description = "SNS topic that receives every alert."
  value       = module.monitoring.alert_topic_arn
}

output "dashboard" {
  description = "CloudWatch dashboard name."
  value       = module.monitoring.dashboard_name
}
