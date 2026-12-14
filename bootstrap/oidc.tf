# Lets GitHub Actions exchange its OIDC token for short-lived AWS credentials,
# so no AWS keys are ever stored in GitHub.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]

  depends_on = [terraform_data.account_guard]
}
