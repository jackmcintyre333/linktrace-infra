############################################################################
# Load and chaos tests (LinkTrace repo, .github/workflows/chaos-and-load.yml).
# The CI role may only launch, command and terminate instances tagged
# linktrace-loadtest-clone, and read the demo Access token. The replica's
# own role is created here, bounded, so CI never needs IAM write access.
############################################################################
locals {
  app_repo_sub   = "repo:${var.github_owner}@${var.github_owner_id}/${var.app_repo}@${var.app_repo_id}"
  loadtest_clone = "linktrace-loadtest-clone"
  ec2_arn        = "arn:${local.partition}:ec2:${var.region}:${var.account_id}"
  ssm_arn        = "arn:${local.partition}:ssm:${var.region}:${var.account_id}"
}

# The replica's instance role: Session Manager plus the demo tunnel token,
# nothing from prod. Same as loadtest/clone/up.sh would create, plus the
# workload boundary.
data "aws_iam_policy_document" "loadtest_clone_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "loadtest_clone" {
  name                 = local.loadtest_clone
  description          = "LinkTrace load-test clone (loadtest/clone)"
  assume_role_policy   = data.aws_iam_policy_document.loadtest_clone_trust.json
  permissions_boundary = aws_iam_policy.workload_boundary.arn
}

resource "aws_iam_role_policy_attachment" "loadtest_clone_ssm" {
  role       = aws_iam_role.loadtest_clone.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "loadtest_clone_demo_token" {
  name = "demo-tunnel-token"
  role = aws_iam_role.loadtest_clone.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "ssm:GetParameter"
      Resource = "${local.ssm_arn}:parameter/linktrace/prod/cloudflare/demo_tunnel_token"
    }]
  })
}

resource "aws_iam_instance_profile" "loadtest_clone" {
  name = local.loadtest_clone
  role = aws_iam_role.loadtest_clone.name
}

# CI role, bound to the "loadtest" GitHub environment of the app repo.
data "aws_iam_policy_document" "loadtest_trust" {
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
      # LinkTrace's tokens still carry the classic subject (no numeric IDs),
      # unlike linktrace-infra's. Accept both, still only from the loadtest
      # environment; drop the classic one once the repo sends the ID form.
      values = [
        "${local.app_repo_sub}:environment:loadtest",
        "repo:${var.github_owner}/${var.app_repo}:environment:loadtest",
      ]
    }
  }
}

resource "aws_iam_role" "loadtest" {
  name                 = "linktrace-ci-loadtest"
  description          = "GitHub Actions load and chaos tests for LinkTrace (replica only, loadtest environment)."
  assume_role_policy   = data.aws_iam_policy_document.loadtest_trust.json
  max_session_duration = 21600 # a soak run takes up to 6 h
}

data "aws_iam_policy_document" "loadtest" {
  statement {
    sid    = "Read"
    effect = "Allow"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeSubnets",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeInstanceCreditSpecifications",
      "cloudwatch:GetMetricStatistics",
      "ssm:GetCommandInvocation",
    ]
    resources = ["*"]
  }

  # Launch only a t4g.small tagged as the replica.
  statement {
    sid       = "LaunchReplicaInstance"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Name"
      values   = [local.loadtest_clone]
    }

    condition {
      test     = "StringEquals"
      variable = "ec2:InstanceType"
      values   = ["t4g.small"]
    }
  }

  statement {
    sid       = "LaunchReplicaVolume"
    effect    = "Allow"
    actions   = ["ec2:RunInstances"]
    resources = ["${local.ec2_arn}:volume/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Name"
      values   = [local.loadtest_clone]
    }
  }

  statement {
    sid     = "LaunchInputs"
    effect  = "Allow"
    actions = ["ec2:RunInstances"]
    resources = [
      "arn:${local.partition}:ec2:${var.region}::image/*",
      "${local.ec2_arn}:subnet/*",
      "${local.ec2_arn}:security-group/*",
      "${local.ec2_arn}:network-interface/*",
    ]
  }

  statement {
    sid       = "TagOnLaunch"
    effect    = "Allow"
    actions   = ["ec2:CreateTags"]
    resources = ["${local.ec2_arn}:instance/*", "${local.ec2_arn}:volume/*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:CreateAction"
      values   = ["RunInstances"]
    }
  }

  statement {
    sid       = "TerminateReplicaOnly"
    effect    = "Allow"
    actions   = ["ec2:TerminateInstances"]
    resources = ["${local.ec2_arn}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:ResourceTag/Name"
      values   = [local.loadtest_clone]
    }
  }

  statement {
    sid       = "PassReplicaRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.loadtest_clone.arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  # up.sh checks the role exists before launching.
  statement {
    sid       = "ReadReplicaRole"
    effect    = "Allow"
    actions   = ["iam:GetRole"]
    resources = [aws_iam_role.loadtest_clone.arn]
  }

  # Commands and the kube API port forward: on the replica only.
  statement {
    sid       = "ReplicaInstanceOnly"
    effect    = "Allow"
    actions   = ["ssm:SendCommand", "ssm:StartSession"]
    resources = ["${local.ec2_arn}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Name"
      values   = [local.loadtest_clone]
    }
  }

  statement {
    sid       = "RunShellScript"
    effect    = "Allow"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:${local.partition}:ssm:${var.region}::document/AWS-RunShellScript"]
  }

  statement {
    sid       = "PortForward"
    effect    = "Allow"
    actions   = ["ssm:StartSession"]
    resources = ["arn:${local.partition}:ssm:${var.region}::document/AWS-StartPortForwardingSession"]
  }

  # Session IDs start with the role session name (loadtest-<run id>).
  statement {
    sid       = "OwnSessions"
    effect    = "Allow"
    actions   = ["ssm:TerminateSession", "ssm:ResumeSession"]
    resources = ["${local.ssm_arn}:session/loadtest-*"]
  }

  statement {
    sid     = "Parameters"
    effect  = "Allow"
    actions = ["ssm:GetParameter"]
    resources = [
      "${local.ssm_arn}:parameter/linktrace/prod/cloudflare/demo_access_client_id",
      "${local.ssm_arn}:parameter/linktrace/prod/cloudflare/demo_access_client_secret",
      "arn:${local.partition}:ssm:${var.region}::parameter/aws/service/ami-amazon-linux-latest/*",
    ]
  }

  statement {
    sid       = "DecryptViaSsm"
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

resource "aws_iam_role_policy" "loadtest" {
  name   = "linktrace-ci-loadtest"
  role   = aws_iam_role.loadtest.id
  policy = data.aws_iam_policy_document.loadtest.json
}

# The same explicit denies as the apply role: no big instances or volumes,
# no touching the CI roles, the boundary or the OIDC provider.
resource "aws_iam_role_policy_attachment" "loadtest_cost_ceiling" {
  role       = aws_iam_role.loadtest.name
  policy_arn = aws_iam_policy.cost_ceiling.arn
}
