output "asg_name" {
  value = module.cluster.asg_name
}

output "data_volume_id" {
  value = module.storage.data_volume_id
}

output "backup_bucket" {
  value = module.storage.backup_bucket_name
}

output "alerts_topic_arn" {
  value = module.observability.alerts_topic_arn
}

output "ssm_parameters" {
  value = module.secrets.parameter_names
}

output "public_url" {
  value = var.domain == "" ? "none yet (Phase 1: use SSM port-forward)" : module.cloudflare[0].url
}

output "demo_url" {
  value = var.domain == "" ? null : module.cloudflare[0].demo_url
}
