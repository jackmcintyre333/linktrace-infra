############################################################################
# Uptime role: lets .github/workflows/uptime.yml email an outage through the
# prod alerts topic (already subscribed to alert_email). It can publish to
# that one topic and do nothing else. Bound to the GitHub environment
# "uptime"; restrict its deployment branches to main.
############################################################################
data "aws_iam_policy_document" "uptime_trust" {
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
      values   = ["${local.github_repo_sub}:environment:uptime"]
    }
  }
}

resource "aws_iam_role" "uptime" {
  name                 = "linktrace-ci-uptime"
  description          = "GitHub Actions uptime check for linktrace-infra: publish outage emails to the alerts topic only."
  assume_role_policy   = data.aws_iam_policy_document.uptime_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "uptime" {
  statement {
    sid       = "PublishOutageAlerts"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = ["arn:${local.partition}:sns:${var.region}:${var.account_id}:linktrace-alerts"]
  }
}

resource "aws_iam_role_policy" "uptime" {
  name   = "linktrace-ci-uptime"
  role   = aws_iam_role.uptime.id
  policy = data.aws_iam_policy_document.uptime.json
}
