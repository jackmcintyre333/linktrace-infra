data "aws_caller_identity" "current" {}

locals {
  ssm_prefix       = "/${var.name}/prod"
  log_group_prefix = "/${var.name}/prod"
  boundary_arn     = "arn:aws:iam::${var.account_id}:policy/${var.name}-workload-boundary"
  infra_repo_url   = "https://github.com/jackmcintyre333/linktrace-infra.git"
}

resource "terraform_data" "account_guard" {
  input = data.aws_caller_identity.current.account_id

  lifecycle {
    precondition {
      condition     = data.aws_caller_identity.current.account_id == var.account_id
      error_message = "Credentials are for account ${data.aws_caller_identity.current.account_id}, not LinkTrace (${var.account_id})."
    }
  }
}

module "network" {
  source = "../../modules/network"

  name              = var.name
  region            = var.region
  availability_zone = var.availability_zone
}

module "storage" {
  source = "../../modules/storage"

  name                     = var.name
  availability_zone        = var.availability_zone
  permissions_boundary_arn = local.boundary_arn
}

module "secrets" {
  source = "../../modules/secrets"

  prefix = local.ssm_prefix
}

# Swap point for EKS: see modules/cluster/eks/README.md.
module "cluster" {
  source = "../../modules/cluster/k3s"

  name                     = var.name
  region                   = var.region
  subnet_id                = module.network.public_subnet_id
  security_group_id        = module.network.node_security_group_id
  instance_type            = var.instance_type
  max_nodes                = var.max_nodes
  data_volume_id           = module.storage.data_volume_id
  backup_bucket_arn        = module.storage.backup_bucket_arn
  permissions_boundary_arn = local.boundary_arn
  ssm_prefix               = local.ssm_prefix
  log_group_prefix         = local.log_group_prefix
  infra_repo_url           = local.infra_repo_url
  schedule_enabled         = var.schedule_enabled
  schedule_down_cron       = var.schedule_down_cron
  schedule_up_cron         = var.schedule_up_cron

  # Parameters and log groups must exist before the first node boots.
  depends_on = [module.secrets, module.observability]
}

module "observability" {
  source = "../../modules/observability"

  name             = var.name
  region           = var.region
  asg_name         = "${var.name}-node"
  alert_email      = var.alert_email
  log_group_prefix = local.log_group_prefix
}

module "budget" {
  source = "../../modules/budget"

  name                   = var.name
  alert_email            = var.alert_email
  monthly_budget_usd     = var.monthly_budget_usd
  create_anomaly_monitor = var.create_anomaly_monitor
}

module "cloudflare" {
  source = "../../modules/cloudflare"
  count  = var.domain == "" ? 0 : 1

  name       = var.name
  account_id = var.cloudflare_account_id
  domain     = var.domain
  zone_name  = var.cloudflare_zone_name == "" ? var.domain : var.cloudflare_zone_name
  ssm_prefix = local.ssm_prefix

  demo_domain = var.demo_domain
  # Only the owner gets past the Access login on the demo hostname.
  demo_access_emails = [var.alert_email]

  depends_on = [module.secrets]
}
