output "workgroup_name" {
  description = "Athena workgroup name."
  value       = aws_athena_workgroup.this.name
}

output "results_bucket" {
  description = "Bucket that stores query results."
  value       = module.results.name
}

output "named_query_ids" {
  description = "Saved query ids, keyed by name."
  value       = { for name, q in aws_athena_named_query.this : name => q.id }
}

output "queries" {
  description = "Saved queries as created: database, description and SQL, keyed by name."
  value = {
    for name, q in aws_athena_named_query.this :
    name => { database = q.database, description = q.description, query = q.query }
  }
}
