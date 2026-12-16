# The most any workload role (the node, DLM) can ever do, whatever policies
# get attached to it later. The apply role can only create roles that carry
# this boundary, so a compromised CI run cannot mint an admin role.
data "aws_iam_policy_document" "workload_boundary" {
  statement {
    sid    = "SessionManagerAndAgent"
    effect = "Allow"
    actions = [
      "ssm:*",
      "ssmmessages:*",
      "ec2messages:*",
      "cloudwatch:PutMetricData",
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:PutRetentionPolicy",
      "logs:Describe*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "ReadSecretsViaSsm"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.region}.amazonaws.com"]
    }
  }

  statement {
    sid    = "Ec2VolumesAndSnapshots"
    effect = "Allow"
    actions = [
      "ec2:Describe*",
      "ec2:AttachVolume",
      "ec2:CreateSnapshot",
      "ec2:CreateSnapshots",
      "ec2:DeleteSnapshot",
      "ec2:CreateTags",
    ]
    resources = ["*"]
  }

  statement {
    sid     = "BackupBucket"
    effect  = "Allow"
    actions = ["s3:GetObject", "s3:PutObject", "s3:ListBucket", "s3:GetBucketLocation"]
    resources = [
      "arn:${local.partition}:s3:::${local.backup_bucket}",
      "arn:${local.partition}:s3:::${local.backup_bucket}/*",
    ]
  }

  statement {
    sid    = "NeverIdentityOrAccountAdmin"
    effect = "Deny"
    actions = [
      "iam:*",
      "organizations:*",
      "account:*",
      "sts:AssumeRole",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "workload_boundary" {
  name        = local.boundary_name
  description = "Permissions boundary for every LinkTrace workload role."
  policy      = data.aws_iam_policy_document.workload_boundary.json

  depends_on = [terraform_data.account_guard]
}
