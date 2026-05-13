provider "aws" {
  region = var.region

  assume_role {
    role_arn = "arn:aws:iam::${var.sandbox_account_id}:role/OrganizationAccountAccessRole"
  }

  default_tags {
    tags = var.tags
  }
}
