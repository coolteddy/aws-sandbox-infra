# Security Baseline Notes

These notes explain the sandbox security baseline in `security_baseline.tf`.
They are intentionally written as learning notes, not just implementation
documentation.

This environment is a personal startup POC. Security services are valuable, but
they are still disposable after validation if ongoing cost is not acceptable.

## Mental Model

GuardDuty, AWS Config, Security Hub, log archive, and the audit account each
have a different job.

```text
GuardDuty   = threat detection
AWS Config  = resource configuration history and snapshots
Security Hub = findings, compliance status, and security dashboard
Log archive = protected evidence vault
Audit account = security analysis and aggregation account
```

AWS Config and the log archive bucket store raw evidence. Security Hub turns
resource state and security service events into findings that are easier to
prioritize and act on.

## GuardDuty

Terraform resource:

```hcl
resource "aws_guardduty_detector" "sandbox" {
  enable = true

  tags = {
    Component = "security"
  }
}
```

GuardDuty enables threat detection in the sandbox account for the configured
region.

This sandbox detector is a member-account detector. It is not the organization
GuardDuty administrator. The audit account owns the delegated-admin detector in
`aws-security-infra` and acts as the central place for organization GuardDuty
configuration and aggregated findings.

Organization-wide GuardDuty also needs AWS Organizations trusted service access.
That is configured from the management/security infrastructure path, not from this
sandbox member-account baseline.

For organization security services, there are three layers: GitHub OIDC lets CI assume
the deployment role, IAM policies let that role call AWS APIs, and AWS Organizations
trusted service access lets services such as GuardDuty and Security Hub operate across
the organization.

It looks for suspicious activity such as unusual API calls, compromised EC2
behavior, communication with suspicious IPs, and attempts to hide activity.

In Terraform, `enable = true` turns GuardDuty on. Setting `enable = false`
would suspend it.

Console result after apply:

- GuardDuty is enabled.
- A detector exists in the region.
- The findings dashboard becomes available.

Destroy behavior:

- Terraform destroy attempts to disable/delete the detector.
- This is blocked if an SCP denies `guardduty:UpdateDetector` or
  `guardduty:DeleteDetector`.

## Security Hub

Terraform resource:

```hcl
resource "aws_securityhub_account" "sandbox" {}
```

This enables AWS Security Hub in the sandbox account and region.

This is a member-account Security Hub setup. It is not the organization delegated
administrator. The audit account owns the delegated-admin Security Hub setup in
`aws-security-infra` and acts as the central findings and compliance hub.

Security Hub is a security findings and compliance service. It collects
findings from AWS security services and evaluates resources against standards.

Security Hub is not the same as AWS Config:

```text
AWS Config = what resources exist and how they changed
Security Hub = which resources are risky or non-compliant
```

Example Security Hub findings:

- S3 bucket allows public read access.
- Root account MFA is not enabled.
- CloudTrail is not enabled in all regions.
- A security group allows SSH from `0.0.0.0/0`.
- An EBS volume is not encrypted.
- GuardDuty detected suspicious EC2 behavior.

Security Hub can be enabled before AWS Config, but many compliance checks need
AWS Config to evaluate resources properly.

## CIS Standard

Terraform resource:

```hcl
resource "aws_securityhub_standards_subscription" "cis" {
  standards_arn = "arn:aws:securityhub:::ruleset/cis-aws-foundations-benchmark/v/1.2.0"

  depends_on = [aws_securityhub_account.sandbox]
}
```

This subscribes Security Hub to the CIS AWS Foundations Benchmark standard.

The CIS subscription turns on a checklist of AWS security best-practice controls,
such as root MFA, CloudTrail coverage, public S3 access, and overly open security
groups. Security Hub reports the results as findings.

AWS Foundational Security Best Practices is a broader AWS-managed standard. It covers
more service-level posture checks, such as encrypted EBS volumes, public RDS, secure
load balancers, ECR image scanning, Lambda settings, and S3 public access. Sandbox
can subscribe to both standards when we want fuller workload-account coverage.

The `depends_on` is important because Security Hub must be enabled before a
standard can be enabled.

Example CIS checks include:

- Root user MFA is enabled.
- CloudTrail is enabled.
- Security groups do not allow unrestricted SSH.
- IAM password policies meet baseline requirements.

## AWS Config IAM Trust Policy

Terraform data source:

```hcl
data "aws_iam_policy_document" "config_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["config.amazonaws.com"]
    }
  }
}
```

This does not create an AWS resource by itself. Terraform uses it to generate
IAM policy JSON.

The generated trust policy says:

```text
AWS Config is allowed to assume this IAM role.
```

Terraform then passes the generated JSON to the IAM role:

```hcl
assume_role_policy = data.aws_iam_policy_document.config_assume_role.json
```

## AWS Config IAM Role

Terraform resource:

```hcl
resource "aws_iam_role" "config" {
  name               = "sandbox-config-recorder-role"
  assume_role_policy = data.aws_iam_policy_document.config_assume_role.json

  tags = {
    Component = "security"
  }
}
```

This creates the IAM role used by AWS Config.

The role trust relationship allows `config.amazonaws.com` to assume the role.
The role permissions are attached by later resources.

Console location:

```text
IAM -> Roles -> sandbox-config-recorder-role
```

## AWS Config Managed Policy

Terraform resource:

```hcl
resource "aws_iam_role_policy_attachment" "config_managed" {
  role       = aws_iam_role.config.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
}
```

This attaches the AWS managed policy `AWS_ConfigRole` to the Config role.

The managed policy gives AWS Config read permissions needed to inspect resource
configuration across AWS services.

This policy does not handle delivery to the log archive S3 bucket. S3 delivery
permissions are added separately.

## AWS Config S3 Delivery Policy

Terraform data source:

```hcl
data "aws_iam_policy_document" "config_delivery" {
  statement {
    effect = "Allow"
    actions = [
      "s3:GetBucketAcl",
      "s3:ListBucket"
    ]
    resources = ["arn:aws:s3:::${var.log_archive_bucket}"]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:PutObject"
    ]
    resources = ["arn:aws:s3:::${var.log_archive_bucket}/AWSLogs/*"]

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }
}
```

This generates the IAM policy JSON that lets AWS Config deliver data to the log
archive bucket.

The first statement allows Config to inspect the bucket:

- `s3:GetBucketAcl`
- `s3:ListBucket`

The second statement allows Config to write objects under:

```text
AWSLogs/*
```

The condition requires:

```text
s3:x-amz-acl = bucket-owner-full-control
```

This matters for cross-account delivery because the log archive account should
own and control the delivered objects.

## AWS Config Inline Delivery Policy

Terraform resource:

```hcl
resource "aws_iam_role_policy" "config_delivery" {
  name   = "sandbox-config-delivery"
  role   = aws_iam_role.config.id
  policy = data.aws_iam_policy_document.config_delivery.json
}
```

This attaches the generated S3 delivery policy to the Config IAM role as an
inline policy.

After this, the Config role has:

- `AWS_ConfigRole` for reading AWS resource configuration.
- `sandbox-config-delivery` for writing Config data to the log archive bucket.

## AWS Config Recorder

Terraform resource:

```hcl
resource "aws_config_configuration_recorder" "sandbox" {
  name     = "default"
  role_arn = aws_iam_role.config.arn

  recording_group {
    all_supported                 = true
    include_global_resource_types = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.config_managed,
    aws_iam_role_policy.config_delivery
  ]
}
```

The recorder defines what AWS Config tracks.

`all_supported = true` records all supported resource types in the region.

`include_global_resource_types = true` also records supported global resource
types, mainly IAM resources.

If multiple regions enable `include_global_resource_types`, AWS will not hard
fail, but it can create duplicate global-resource recordings and extra
cost/noise. A common pattern is to record global resources in one home region.

AWS allows only one configuration recorder per account/region.

## AWS Config Delivery Channel

Terraform resource:

```hcl
resource "aws_config_delivery_channel" "sandbox" {
  name           = "default"
  s3_bucket_name = var.log_archive_bucket

  snapshot_delivery_properties {
    delivery_frequency = "TwentyFour_Hours"
  }

  depends_on = [aws_config_configuration_recorder.sandbox]
}
```

The delivery channel defines where AWS Config sends configuration data.

`s3_bucket_name = var.log_archive_bucket` points to the log archive S3 bucket.
That bucket should be created outside this repo.

`delivery_frequency = "TwentyFour_Hours"` means AWS Config delivers full
configuration snapshots every 24 hours. Config can still record resource changes
as they occur; this setting is for full snapshot delivery.

AWS allows only one delivery channel per account/region.

## AWS Config Recorder Status

Terraform resource:

```hcl
resource "aws_config_configuration_recorder_status" "sandbox" {
  name       = aws_config_configuration_recorder.sandbox.name
  is_enabled = true

  depends_on = [aws_config_delivery_channel.sandbox]
}
```

This is the on/off switch for AWS Config recording.

```text
is_enabled = true  -> start recording
is_enabled = false -> stop recording
```

Stopping recording does not delete the recorder or delivery channel.

Simple model:

```text
configuration recorder        = what to record
delivery channel              = where to send it
configuration recorder status = on/off switch
```

## What AWS Config Sends To The Log Archive Bucket

AWS Config does not send application logs.

It sends configuration data, such as:

- configuration snapshots
- configuration history
- configuration items
- compliance evaluation results, if Config rules are used

Example data:

```text
Security group sg-123 changed.
Old ingress: port 22 from 10.0.0.0/8
New ingress: port 22 from 0.0.0.0/0
```

Example S3 path shape:

```text
AWSLogs/<account-id>/Config/eu-west-2/<year>/<month>/<day>/ConfigSnapshot/...
```

Useful distinction:

```text
CloudTrail = who did what API action
AWS Config = what resources exist and how their configuration changed
```

## Log Archive Account vs Audit Account

The log archive account and audit account are intentionally separate.

```text
log-archive account = protected evidence vault
audit account       = security operations and analysis
```

The log archive account stores raw evidence, such as CloudTrail logs and Config
snapshots/history.

The audit account performs analysis and aggregation through services such as:

- Security Hub delegated administration
- GuardDuty delegated administration
- AWS Config aggregators
- Athena, SIEM, or Security Lake integrations

This separation reduces blast radius. Security tools and analysts can review
findings without owning the raw evidence store.

## SCP Cleanup Notes

The organization SCP may deny disabling security monitoring services.

GuardDuty cleanup can be blocked by:

```text
guardduty:UpdateDetector
guardduty:DeleteDetector
```

AWS Config cleanup can be blocked by:

```text
config:StopConfigurationRecorder
config:DeleteDeliveryChannel
config:DeleteConfigurationRecorder
```

For lab cleanup:

1. Temporarily relax the relevant SCP statements.
2. Run `terraform destroy` from this repo.
3. Re-run the organization infrastructure to restore SCP guardrails.

When the SCP is attached at the organization root, changing it affects every
account in the organization. Keep that window short.

For this POC, cleanup order matters:

1. Destroy high-cost TGW/EC2 test resources first.
2. Keep the security baseline long enough to verify audit visibility.
3. Destroy GuardDuty, Security Hub, and AWS Config only if ongoing cost is not
   acceptable.
4. Restore the SCP guardrails after security cleanup.

## Manual Learning Guidance

GuardDuty and Security Hub are simple to enable/disable manually in the Console.

AWS Config is more awkward for manual cleanup because the recorder and delivery
channel are singleton resources. If created manually, Terraform may later need
imports or cleanup before it can create them.

Cleanest learning path:

```text
Review AWS Config Console screens, but do not complete setup.
Let Terraform create AWS Config.
Inspect the created resources in the Console afterward.
```

If AWS Config is manually created and must be cleaned up, the clean delete order
is:

```text
stop configuration recorder
delete delivery channel
delete configuration recorder
```
