variable "name" {
  description = "Name of the IAM role assumed by GitHub Actions."
  type        = string
}

variable "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC identity provider in this account."
  type        = string
}

variable "allowed_subjects" {
  description = <<-EOT
    GitHub OIDC `sub` claims allowed to assume this role. Wildcards permitted.
    Examples:
      repo:zayment-org/zayment-infra:ref:refs/heads/main
      repo:zayment-org/zayment-infra:environment:prod
      repo:zayment-org/zayment-infra:pull_request
  EOT

  type = list(string)

  validation {
    condition = alltrue([
      for s in var.allowed_subjects : startswith(s, "repo:") && !strcontains(s, "repo:*")
    ])
    error_message = "Each subject must start with repo:<org>/<repo> and must not wildcard the repository - that would let any repo assume this role."
  }
}

variable "allowed_refs" {
  description = <<-EOT
    Git refs allowed to assume this role, matched against the token's `ref` claim
    (e.g. refs/heads/main). Empty places no ref restriction.

    Use this to pin an environment's apply role to its own branch. Leave it empty
    for roles used by `pull_request` events - their ref claim is
    refs/pull/<n>/merge, so a branch pattern would never match.
  EOT

  type    = list(string)
  default = []
}

variable "state_bucket_arn" {
  description = "ARN of the S3 bucket holding Terraform state."
  type        = string
}

variable "state_key_prefixes" {
  description = "State key prefixes this role may read and write, e.g. [\"prod/*\"]. Keeps a dev role out of prod state."
  type        = list(string)
  default     = ["*"]
}

variable "lock_table_arn" {
  description = "ARN of the DynamoDB state lock table."
  type        = string
}

variable "state_kms_key_arn" {
  description = "KMS key ARN encrypting the state bucket, if SSE-KMS is used."
  type        = string
  default     = ""
}

variable "managed_policy_arns" {
  description = "Managed policy ARNs granting the role its Terraform provisioning permissions."
  type        = list(string)
  default     = []
}

variable "inline_policies" {
  description = "Additional inline policies as a map of policy name to JSON document."
  type        = map(string)
  default     = {}
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary attached to the role. Strongly recommended for the prod role."
  type        = string
  default     = ""
}

variable "max_session_duration" {
  description = "Maximum session length in seconds. Keep it just above the longest expected apply."
  type        = number
  default     = 3600
}

variable "tags" {
  description = "Tags applied to the role."
  type        = map(string)
  default     = {}
}
