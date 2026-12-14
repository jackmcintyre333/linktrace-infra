variable "name" {
  type = string
}

variable "account_id" {
  description = "Cloudflare account ID."
  type        = string
}

variable "domain" {
  description = "Public hostname for the app, e.g. linktrace.example.com or the apex."
  type        = string
}

variable "zone_name" {
  description = "Cloudflare zone that holds var.domain (the registered domain)."
  type        = string
}

variable "origin_service" {
  type    = string
  default = "http://frontend.linktrace.svc.cluster.local:80"
}

variable "ssm_prefix" {
  type = string
}
