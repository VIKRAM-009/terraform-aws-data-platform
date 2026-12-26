# One-time setup, applied with local state before anything else:
#   * the S3 bucket that holds every environment's remote state
#     (locking uses S3 lock files, so no DynamoDB table is needed), and
#   * optionally, a GitHub Actions OIDC role that CI uses to run `terraform plan`
#     without long-lived AWS keys.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Component = "bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  partition    = data.aws_partition.current.partition
  state_bucket = "${var.project}-tfstate-${local.account_id}-${var.region}"
  github_oidc  = var.github_repository != null
}

module "state_bucket" {
  source = "../modules/secure_bucket"

  bucket_name   = local.state_bucket
  force_destroy = false

  lifecycle_rules = [{
    id                         = "expire-old-state-versions"
    noncurrent_expiration_days = 90
  }]
}

# --- GitHub Actions plan role (optional) ---------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  count = local.github_oidc ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_assume" {
  count = local.github_oidc ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:*"]
    }
  }
}

resource "aws_iam_role" "github_plan" {
  count = local.github_oidc ? 1 : 0

  name                 = "${var.project}-github-plan"
  description          = "Read-only role GitHub Actions assumes to run terraform plan"
  assume_role_policy   = data.aws_iam_policy_document.github_assume[0].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "github_plan_read_only" {
  count = local.github_oidc ? 1 : 0

  role       = aws_iam_role.github_plan[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "github_state" {
  count = local.github_oidc ? 1 : 0

  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [module.state_bucket.arn]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${module.state_bucket.arn}/*"]
  }

  # `plan` takes the state lock, which is a .tflock object next to the state.
  statement {
    sid       = "ManageLockFiles"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${module.state_bucket.arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "github_state" {
  count = local.github_oidc ? 1 : 0

  name   = "terraform-state"
  role   = aws_iam_role.github_plan[0].id
  policy = data.aws_iam_policy_document.github_state[0].json
}
