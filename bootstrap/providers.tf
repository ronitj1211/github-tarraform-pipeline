provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge(
      {
        Project   = var.project
        Layer     = "bootstrap"
        ManagedBy = "terraform"
        Repo      = var.github_repository
      },
      var.tags,
    )
  }
}
