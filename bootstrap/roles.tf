############################################################################
# Plan roles. Each is bound to a GitHub environment (the OIDC subject is
# "environment:<name>"), so the repository settings decide who may run it:
#
#   main-plan  plans on main and saves the plan that deploy applies. Restrict
#              its deployment branches to main.
#   pr-plan    plans pull requests. Give it required reviewers: the plan
#              reads Terraform state, which holds secret values.
#
# Pull requests used to share the main role, so code in any same-repo branch
# could overwrite the saved main plan that the approved deploy then applied.
############################################################################
data "aws_iam_policy_document" "plan_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.github_repo_sub}:environment:main-plan"]
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = "linktrace-ci-plan"
  description          = "GitHub Actions terraform plan for linktrace-infra on main (read-only, saves the plan)."
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan_extra" {
  statement {
    sid       = "StateLockFile"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*.tflock"]
  }

  # Saved plans go to the private state bucket, not GitHub artifacts: the
  # repo is public and a plan file contains sensitive inputs.
  statement {
    sid       = "SavedPlans"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/plans/*"]
  }

  # terraform refreshes SecureString parameters with decryption.
  statement {
    sid       = "DecryptSsmParameters"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "plan_extra" {
  name   = "linktrace-ci-plan-extra"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_extra.json
}

############################################################################
# Pull-request plan role: what a plan needs to refresh, and nothing that
# lets PR code change what deploy applies or read data a plan never needs.
############################################################################
data "aws_iam_policy_document" "plan_pr_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.github_repo_sub}:environment:pr-plan"]
    }
  }
}

resource "aws_iam_role" "plan_pr" {
  name                 = "linktrace-ci-plan-pr"
  description          = "GitHub Actions terraform plan for linktrace-infra pull requests (read-only, no saved plans, no backups)."
  assume_role_policy   = data.aws_iam_policy_document.plan_pr_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_pr_readonly" {
  role       = aws_iam_role.plan_pr.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan_pr_extra" {
  statement {
    sid       = "StateLockFile"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*.tflock"]
  }

  statement {
    sid       = "DecryptSsmParameters"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.region}.amazonaws.com"]
    }
  }

  # ReadOnlyAccess allows these; a plan needs neither.
  statement {
    sid       = "NoSavedPlans"
    effect    = "Deny"
    actions   = ["s3:PutObject", "s3:DeleteObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/plans/*"]
  }

  statement {
    sid       = "NoBackupData"
    effect    = "Deny"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["arn:${local.partition}:s3:::linktrace-backups-${var.account_id}/*"]
  }
}

resource "aws_iam_role_policy" "plan_pr_extra" {
  name   = "linktrace-ci-plan-pr-extra"
  role   = aws_iam_role.plan_pr.id
  policy = data.aws_iam_policy_document.plan_pr_extra.json
}

############################################################################
# Apply role: only the "prod" GitHub environment (manual approval).
############################################################################
data "aws_iam_policy_document" "apply_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.github_repo_sub}:environment:prod"]
    }
  }
}

resource "aws_iam_role" "apply" {
  name                 = "linktrace-ci-apply"
  description          = "GitHub Actions terraform apply for linktrace-infra (prod environment only)."
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

# Everything except IAM, Organizations and Account management.
resource "aws_iam_role_policy_attachment" "apply_poweruser" {
  role       = aws_iam_role.apply.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "apply_iam" {
  statement {
    sid       = "ReadIam"
    effect    = "Allow"
    actions   = ["iam:Get*", "iam:List*"]
    resources = ["*"]
  }

  # New roles must carry the workload boundary.
  statement {
    sid       = "CreateBoundedRoles"
    effect    = "Allow"
    actions   = ["iam:CreateRole", "iam:PutRolePermissionsBoundary"]
    resources = ["arn:${local.partition}:iam::${var.account_id}:role/linktrace-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [local.boundary_arn]
    }
  }

  statement {
    sid    = "ManageLinktraceRoles"
    effect = "Allow"
    actions = [
      "iam:DeleteRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:UpdateAssumeRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
    ]
    resources = ["arn:${local.partition}:iam::${var.account_id}:role/linktrace-*"]
  }

  statement {
    sid       = "PassLinktraceRoles"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = ["arn:${local.partition}:iam::${var.account_id}:role/linktrace-*"]
  }

  statement {
    sid    = "ManageLinktraceInstanceProfiles"
    effect = "Allow"
    actions = [
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:UntagInstanceProfile",
    ]
    resources = ["arn:${local.partition}:iam::${var.account_id}:instance-profile/linktrace-*"]
  }

  statement {
    sid    = "ManageLinktracePolicies"
    effect = "Allow"
    actions = [
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:SetDefaultPolicyVersion",
      "iam:TagPolicy",
      "iam:UntagPolicy",
    ]
    resources = ["arn:${local.partition}:iam::${var.account_id}:policy/linktrace-*"]
  }
}

resource "aws_iam_role_policy" "apply_iam" {
  name   = "linktrace-ci-apply-iam"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply_iam.json
}

# Explicit denies beat every allow above: the hard cost ceiling, and no way
# for CI to loosen its own guard rails.
data "aws_iam_policy_document" "cost_ceiling" {
  statement {
    sid    = "NoExpensiveServices"
    effect = "Deny"
    actions = [
      "ec2:CreateNatGateway",
      "ec2:AllocateAddress",
      "ec2:CreateTransitGateway",
      "ec2:CreateClientVpnEndpoint",
      "ec2:PurchaseReservedInstancesOffering",
      "ec2:RequestSpotFleet",
      "elasticloadbalancing:CreateLoadBalancer",
      "rds:Create*",
      "eks:Create*",
      "elasticache:Create*",
      "savingsplans:CreateSavingsPlan",
      "globalaccelerator:Create*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "OnlySmallInstances"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = ["arn:${local.partition}:ec2:*:${var.account_id}:instance/*"]

    condition {
      test     = "StringNotEquals"
      variable = "ec2:InstanceType"
      values   = var.allowed_instance_types
    }
  }

  statement {
    sid       = "OnlySmallVolumes"
    effect    = "Deny"
    actions   = ["ec2:CreateVolume"]
    resources = ["*"]

    condition {
      test     = "NumericGreaterThan"
      variable = "ec2:VolumeSize"
      values   = [tostring(var.max_volume_size_gb)]
    }
  }

  statement {
    sid     = "ProtectGuardRails"
    effect  = "Deny"
    actions = ["iam:*"]
    resources = [
      "arn:${local.partition}:iam::${var.account_id}:role/linktrace-ci-*",
      "arn:${local.partition}:iam::${var.account_id}:policy/linktrace-ci-*",
      local.boundary_arn,
      "arn:${local.partition}:iam::${var.account_id}:oidc-provider/*",
    ]
  }

  statement {
    sid       = "NoBoundaryRemoval"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary", "iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile"]
    resources = ["*"]
  }

  statement {
    sid    = "ProtectStateBucket"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:PutBucketPolicy",
      "s3:DeleteBucketPolicy",
      "s3:PutBucketVersioning",
      "s3:PutLifecycleConfiguration",
    ]
    resources = [aws_s3_bucket.tfstate.arn]
  }
}

resource "aws_iam_policy" "cost_ceiling" {
  name        = "linktrace-ci-cost-ceiling"
  description = "Explicit denies for the CI apply role: expensive services, large instances/volumes, and changes to its own guard rails."
  policy      = data.aws_iam_policy_document.cost_ceiling.json
}

resource "aws_iam_role_policy_attachment" "apply_cost_ceiling" {
  role       = aws_iam_role.apply.name
  policy_arn = aws_iam_policy.cost_ceiling.arn
}
