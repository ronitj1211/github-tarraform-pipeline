project           = "zayment"
aws_region        = "ap-south-1"
github_repository = "zayment-org/zayment-infra"

state_bucket_name = "zayment-terraform-state"
lock_table_name   = "zayment-tf-lock"

environments = ["dev", "staging", "prod"]

noncurrent_version_retention_days = 90
create_oidc_provider              = true
