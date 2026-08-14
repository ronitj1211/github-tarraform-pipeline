provider "aws" {
  region = var.aws_region

  # Refuses to run if the assumed credentials belong to another account - the
  # cheapest possible guard against applying dev config into prod.
  allowed_account_ids = length(var.allowed_account_ids) > 0 ? var.allowed_account_ids : null

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Repo        = var.github_repository
      Owner       = var.owner
      CostCenter  = var.cost_center
    }
  }
}
