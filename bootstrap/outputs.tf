output "state_bucket_name" {
  description = "S3 bucket holding Terraform state. Use it in every environment's backend.tf."
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "ARN of the state bucket."
  value       = aws_s3_bucket.state.arn
}

output "lock_table_name" {
  description = "DynamoDB table used for state locking."
  value       = aws_dynamodb_table.lock.id
}

output "state_kms_key_arn" {
  description = "KMS key encrypting state objects."
  value       = module.state_kms.key_arn
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC identity provider."
  value       = local.oidc_provider_arn
}

output "plan_role_arns" {
  description = "Read-only roles used on pull requests. Set these as repository variables AWS_PLAN_ROLE_ARN_DEV / _STAGING / _PROD."
  value       = { for env, mod in module.github_actions_plan_role : env => mod.role_arn }
}

output "apply_role_arns" {
  description = "Write roles used on merge to an environment branch. Set each as the AWS_ROLE_ARN variable on the matching GitHub Environment."
  value       = { for env, mod in module.github_actions_apply_role : env => mod.role_arn }
}

output "environment_branches" {
  description = "Branch that owns each environment. Use these when configuring deployment branch rules and branch protection."
  value       = local.environment_branches
}

output "next_steps" {
  description = "What to configure in GitHub once this layer is applied."
  value       = <<-EOT
    1. Settings > Secrets and variables > Actions > Variables (repository scope):
         AWS_PLAN_ROLE_ARN_DEV      = <plan_role_arns.dev>
         AWS_PLAN_ROLE_ARN_STAGING  = <plan_role_arns.staging>
         AWS_PLAN_ROLE_ARN_PROD     = <plan_role_arns.prod>
    2. Settings > Environments: create dev, staging and prod.
       On each, add an environment variable AWS_ROLE_ARN = <apply_role_arns.<env>>.
    3. On the prod environment add required reviewers - that is the manual apply gate.
    4. On each environment, set "Deployment branches and tags" to the single
       branch that owns it: dev -> dev, staging -> staging, prod -> main.
       The apply roles are pinned to the same branches in their trust policies,
       so both GitHub and AWS have to agree before an apply can run.
    5. Optional: add the SLACK_WEBHOOK_URL secret for apply notifications.
    6. Uncomment the S3 backend in bootstrap/versions.tf and run:
         terraform init -migrate-state
  EOT
}
