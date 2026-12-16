data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  partition     = data.aws_partition.current.partition
  state_bucket  = "linktrace-tfstate-${var.account_id}"
  backup_bucket = "linktrace-backups-${var.account_id}"
  boundary_name = "linktrace-workload-boundary"
  boundary_arn  = "arn:${local.partition}:iam::${var.account_id}:policy/${local.boundary_name}"
  # GitHub's OIDC subject carries the numeric owner and repo IDs, e.g.
  # repo:jackmcintyre333@131042229/linktrace-infra@1496994308:pull_request.
  # The IDs never change, so a deleted-and-recreated repo of the same name
  # can't assume these roles.
  github_repo_sub = "repo:${var.github_owner}@${var.github_owner_id}/${var.infra_repo}@${var.infra_repo_id}"
}

# Fail fast if the CLI is pointed at the wrong account.
resource "terraform_data" "account_guard" {
  input = local.account_id

  lifecycle {
    precondition {
      condition     = local.account_id == var.account_id
      error_message = "These credentials are for account ${local.account_id}, not the LinkTrace account ${var.account_id}."
    }
  }
}
