output "kms_key_arn" {
  description = "ARN of the lake's KMS key."
  value       = aws_kms_key.lake.arn
}

output "kms_key_alias" {
  description = "Alias of the lake's KMS key."
  value       = aws_kms_alias.lake.name
}

output "buckets" {
  description = "Name and ARN of each layer's bucket, keyed by layer."
  value       = { for layer, bucket in module.layer : layer => { name = bucket.name, arn = bucket.arn } }
}

output "access_log_bucket" {
  description = "Name of the bucket that receives S3 server access logs."
  value       = module.access_logs.name
}
