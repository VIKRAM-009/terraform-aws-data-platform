output "state_bucket" {
  description = "Bucket that stores remote state for every environment."
  value       = module.state_bucket.name
}

output "backend_config" {
  description = "Contents for environments/<env>/backend.hcl."
  value = {
    for env in ["dev", "prod"] : env => <<-EOT
      bucket       = "${module.state_bucket.name}"
      key          = "${env}/platform.tfstate"
      region       = "${var.region}"
      encrypt      = true
      use_lockfile = true
    EOT
  }
}

output "github_plan_role_arn" {
  description = "Role for the CI plan job; store it as the AWS_PLAN_ROLE_ARN repository variable."
  value       = one(aws_iam_role.github_plan[*].arn)
}
