variable "region" {
  description = "AWS region for sandbox infrastructure."
  type        = string
  default     = "eu-west-2"
}

variable "sandbox_account_id" {
  description = "Sandbox AWS account ID. Used only to build the provider assume-role ARN."
  type        = string
}

variable "tgw_id" {
  description = "Shared-services Transit Gateway ID. Pass this from the shared-services stack output."
  type        = string
}

variable "log_archive_bucket" {
  description = "Log-archive S3 bucket name for AWS Config delivery."
  type        = string
}

variable "tgw_test_account_ids" {
  description = "Temporary explicit account IDs participating in the TGW test, such as the management account. Set to [] after the test."
  type        = list(string)
  default     = []
}

variable "management_test_vpc_cidr" {
  description = "Temporary management TGW test VPC CIDR."
  type        = string
  default     = "10.0.0.0/16"
}

variable "shared_services_vpc_cidr" {
  description = "Shared-services VPC CIDR used for TGW routing."
  type        = string
  default     = "10.1.0.0/16"
}

variable "create_tgw_test_instance" {
  description = "Create the temporary sandbox EC2 instance for TGW connectivity testing."
  type        = bool
  default     = false
}

variable "test_user_role_arn" {
  description = "IAM role ARN for the test 'new user' Access Entry demo (Session 5 — New user access). Local value only, set in terraform.tfvars."
  type        = string
}

variable "tags" {
  description = "Default tags applied to sandbox resources."
  type        = map(string)
  default = {
    Project     = "aws-sandbox-infra"
    ManagedBy   = "terraform"
    Environment = "sandbox"
  }
}
