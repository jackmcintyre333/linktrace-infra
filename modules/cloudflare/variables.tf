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

variable "demo_domain" {
  description = "Hostname for app-repo CI previews, e.g. demo.linktrace.org. Empty = no demo tunnel."
  type        = string
  default     = ""
}

variable "demo_origin_service" {
  description = "Where the demo tunnel sends traffic: the k3d ingress on the CI runner."
  type        = string
  default     = "http://localhost:8080"
}

variable "demo_access_emails" {
  description = "Emails allowed through the Cloudflare Access login in front of demo_domain. Required when demo_domain is set."
  type        = list(string)
  default     = []
  sensitive   = true
}
