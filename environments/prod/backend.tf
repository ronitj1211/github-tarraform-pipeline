terraform {
  backend "s3" {
    bucket         = "zayment-terraform-state"
    key            = "prod/platform/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "zayment-tf-lock"
    encrypt        = true
  }
}
