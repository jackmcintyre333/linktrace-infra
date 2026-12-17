variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "security_group_id" {
  type = string
}

variable "instance_type" {
  description = "Node size. Only t4g.micro/t4g.small fit the $20 cap (and the apply role denies anything else)."
  type        = string
  default     = "t4g.small"

  validation {
    condition     = contains(["t4g.micro", "t4g.small"], var.instance_type)
    error_message = "Only t4g.micro or t4g.small fit the $20/month budget."
  }
}

variable "max_nodes" {
  description = "ASG max size. Node autoscaling is off (1) by design; raise to allow more."
  type        = number
  default     = 1
}

# 8 GB filled up (OS, 2 GB swapfile, container images) and the kubelet
# evicted pods under DiskPressure.
variable "root_volume_size_gb" {
  type    = number
  default = 16
}

variable "data_volume_id" {
  type = string
}

variable "backup_bucket_arn" {
  type = string
}

variable "permissions_boundary_arn" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "log_group_prefix" {
  type = string
}

variable "infra_repo_url" {
  type = string
}

variable "schedule_enabled" {
  description = "Scale the node to zero overnight."
  type        = bool
  default     = true
}

variable "schedule_down_cron" {
  type    = string
  default = "0 1 * * *"
}

variable "schedule_up_cron" {
  type    = string
  default = "0 7 * * *"
}

variable "schedule_time_zone" {
  type    = string
  default = "America/New_York"
}
