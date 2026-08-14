terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.40, < 6.0.0"
    }
  }

  # Chicken-and-egg: this layer creates the S3 bucket and DynamoDB table that
  # every other layer uses as its backend, so it starts with local state.
  #
  # After the first apply, uncomment the block below and run:
  #   terraform init -migrate-state
  # then commit the resulting terraform.tfstate-free repo state.
  #
  # backend "s3" {
  #   bucket         = "zayment-terraform-state"
  #   key            = "bootstrap/terraform.tfstate"
  #   region         = "ap-south-1"
  #   dynamodb_table = "zayment-tf-lock"
  #   encrypt        = true
  # }
}
