terraform {
  backend "s3" {
    bucket         = "zayment-terraform-state"
    key            = "staging/platform/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "zayment-tf-lock"
    encrypt        = true
  }
}
