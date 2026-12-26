variable "project" {
  description = "Short project name; must match the environments' project."
  type        = string
  default     = "weather"
}

variable "region" {
  description = "Region of the state bucket."
  type        = string
  default     = "ap-south-1"
}

variable "github_repository" {
  description = "GitHub repository (owner/name) allowed to assume the CI plan role. Null skips the role. An account can hold only one GitHub OIDC provider; import it if it already exists."
  type        = string
  default     = null

  validation {
    condition     = var.github_repository == null || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}
