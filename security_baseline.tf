# POC security teardown: Security Hub and AWS Config were enabled in sandbox
# only to validate centralized findings and cross-account Config delivery.
# Keep the tested configuration documented here while Terraform removes the
# billable resources. GuardDuty is organization-managed in aws-security-infra.
#
# resource "aws_securityhub_account" "sandbox" {}
#
# resource "aws_securityhub_standards_subscription" "cis" {
#   standards_arn = "arn:aws:securityhub:::ruleset/cis-aws-foundations-benchmark/v/1.2.0"
#
#   depends_on = [aws_securityhub_account.sandbox]
# }
#
# data "aws_iam_policy_document" "config_assume_role" {
#   statement {
#     effect  = "Allow"
#     actions = ["sts:AssumeRole"]
#
#     principals {
#       type        = "Service"
#       identifiers = ["config.amazonaws.com"]
#     }
#   }
# }
#
# resource "aws_iam_role" "config" {
#   name               = "sandbox-config-recorder-role"
#   assume_role_policy = data.aws_iam_policy_document.config_assume_role.json
#
#   tags = {
#     Component = "security"
#   }
# }
#
# resource "aws_iam_role_policy_attachment" "config_managed" {
#   role       = aws_iam_role.config.name
#   policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
# }
#
# data "aws_iam_policy_document" "config_delivery" {
#   statement {
#     effect = "Allow"
#     actions = [
#       "s3:GetBucketAcl",
#       "s3:ListBucket"
#     ]
#     resources = ["arn:aws:s3:::${var.log_archive_bucket}"]
#   }
#
#   statement {
#     effect = "Allow"
#     actions = [
#       "s3:PutObject"
#     ]
#     resources = ["arn:aws:s3:::${var.log_archive_bucket}/AWSLogs/*"]
#
#     condition {
#       test     = "StringEquals"
#       variable = "s3:x-amz-acl"
#       values   = ["bucket-owner-full-control"]
#     }
#   }
# }
#
# resource "aws_iam_role_policy" "config_delivery" {
#   name   = "sandbox-config-delivery"
#   role   = aws_iam_role.config.id
#   policy = data.aws_iam_policy_document.config_delivery.json
# }
#
# resource "aws_config_configuration_recorder" "sandbox" {
#   name     = "default"
#   role_arn = aws_iam_role.config.arn
#
#   recording_group {
#     all_supported                 = true
#     include_global_resource_types = true
#   }
#
#   depends_on = [
#     aws_iam_role_policy_attachment.config_managed,
#     aws_iam_role_policy.config_delivery
#   ]
# }
#
# resource "aws_config_delivery_channel" "sandbox" {
#   name           = "default"
#   s3_bucket_name = var.log_archive_bucket
#
#   snapshot_delivery_properties {
#     delivery_frequency = "TwentyFour_Hours"
#   }
#
#   depends_on = [aws_config_configuration_recorder.sandbox]
# }
#
# resource "aws_config_configuration_recorder_status" "sandbox" {
#   name       = aws_config_configuration_recorder.sandbox.name
#   is_enabled = true
#
#   depends_on = [aws_config_delivery_channel.sandbox]
# }
