variable "region" {
  type    = string
  default = "us-east-2"
}

variable "availability_zone" {
  type    = string
  default = "us-east-2a"
}

variable "account_id" {
  description = "Guard: plans fail unless the credentials are for this account."
  type        = string
  default     = "831665361266"
}

variable "name" {
  type    = string
  default = "linktrace"
}

variable "alert_email" {
  description = "Where alarms and budget alerts go. Set via TF_VAR_alert_email (GitHub secret ALERT_EMAIL); never committed, the repo is public."
  type        = string
  sensitive   = true
}

variable "instance_type" {
  type    = string
  default = "t4g.small"
}

variable "max_nodes" {
  type    = number
  default = 1
}

variable "schedule_enabled" {
  description = "Scale the node to zero 01:00-07:00 America/New_York."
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

variable "monthly_budget_usd" {
  type    = number
  default = 20
}

variable "create_anomaly_monitor" {
  type    = bool
  default = true
}

variable "domain" {
  description = "Phase 2: public hostname on Cloudflare. Empty = no Cloudflare resources."
  type        = string
  default     = ""
}

variable "demo_domain" {
  description = "Hostname for app-repo CI previews (a separate tunnel). Empty = none."
  type        = string
  default     = ""
}

variable "cloudflare_zone_name" {
  description = "Cloudflare zone holding var.domain. Defaults to var.domain (apex)."
  type        = string
  default     = ""
}

variable "cloudflare_account_id" {
  description = "Set via TF_VAR_cloudflare_account_id (GitHub variable CLOUDFLARE_ACCOUNT_ID)."
  type        = string
  default     = ""
}
