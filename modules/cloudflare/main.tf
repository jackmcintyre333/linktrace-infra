# Phase 2: public entry through a named Cloudflare Tunnel. cloudflared runs
# in the cluster (linktrace-gitops components/cloudflared) and dials out, so
# the node keeps zero inbound ports. TLS and DDoS protection are Cloudflare's.
data "cloudflare_zone" "this" {
  filter = {
    name = var.zone_name
  }
}

resource "random_bytes" "tunnel_secret" {
  length = 32
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "this" {
  account_id    = var.account_id
  name          = var.name
  config_src    = "cloudflare"
  tunnel_secret = random_bytes.tunnel_secret.base64
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "this" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.this.id

  config = {
    ingress = [
      {
        hostname = var.domain
        service  = var.origin_service
      },
      {
        service = "http_status:404"
      },
    ]
  }
}

resource "cloudflare_dns_record" "app" {
  zone_id = data.cloudflare_zone.this.zone_id
  name    = var.domain
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.this.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
  comment = "LinkTrace via Cloudflare Tunnel (managed by linktrace-infra)"
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "this" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.this.id
}

resource "aws_ssm_parameter" "tunnel_token" {
  name        = "${var.ssm_prefix}/cloudflare/tunnel_token"
  description = "cloudflared tunnel token, read by External Secrets in the cluster."
  type        = "SecureString"
  value       = data.cloudflare_zero_trust_tunnel_cloudflared_token.this.token
}

resource "cloudflare_web_analytics_site" "this" {
  account_id   = var.account_id
  zone_tag     = data.cloudflare_zone.this.zone_id
  auto_install = true
}
