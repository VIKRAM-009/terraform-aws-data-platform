output "alert_topic_arn" {
  description = "ARN of the alert topic."
  value       = aws_sns_topic.alerts.arn
}

output "dashboard_name" {
  description = "Name of the CloudWatch dashboard."
  value       = aws_cloudwatch_dashboard.pipeline.dashboard_name
}

output "budget_name" {
  description = "Name of the monthly budget, or null when none was created."
  value       = one(aws_budgets_budget.monthly[*].name)
}
