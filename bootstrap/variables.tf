variable "project" {
  description = "Project name used as a prefix for bootstrap resources."
  type        = string
  default     = "zayment"
}

variable "aws_region" {
  description = "Region hosting the state bucket, lock table and IAM resources."
  type        = string
  default     = "ap-south-1"
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the Terraform roles, in org/repo form."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in org/repo form, e.g. zayment-org/zayment-infra."
  }
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform state."
  type        = string
  default     = "zayment-terraform-state"
}

variable "lock_table_name" {
  description = "DynamoDB table name used for state locking."
  type        = string
  default     = "zayment-tf-lock"
}

variable "environments" {
  description = "Environments that get their own CI role and state prefix."
  type        = list(string)
  default     = ["dev", "staging", "prod"]
}

variable "environment_branches" {
  description = <<-EOT
    Long-lived branch that owns each environment. A merge into the branch applies
    that environment, and the environment's apply role is pinned to it.

    Must match the branch → environment mapping in .github/workflows/terraform-plan.yml
    and terraform-apply.yml. Environments absent from this map default to a branch
    of the same name.
  EOT

  type = map(string)

  default = {
    dev     = "dev"
    staging = "staging"
    prod    = "main"
  }
}

variable "noncurrent_version_retention_days" {
  description = "How long superseded state versions are kept before expiring. This is the state rollback window."
  type        = number
  default     = 90
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set false if the account already has one."
  type        = bool
  default     = true
}

variable "github_oidc_thumbprints" {
  description = "Thumbprints for GitHub's OIDC issuer. AWS no longer validates these for token.actions.githubusercontent.com, but the API still requires the field."
  type        = list(string)
  default = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

variable "prod_permissions_boundary_arn" {
  description = "Optional permissions boundary applied to the prod CI role."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to all bootstrap resources."
  type        = map(string)
  default     = {}
}
