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

# The Web Analytics site still exists (auto-installed on the zone) but is no
# longer managed here: Cloudflare refuses to read it with the CI API token,
# even with Account Settings: Edit, which blocked every plan. destroy = false
# drops it from state without deleting it; manage it in the dashboard.
removed {
  from = cloudflare_web_analytics_site.this

  lifecycle {
    destroy = false
  }
}

# Demo: a second tunnel for app-repo CI previews at var.demo_domain. It must
# be separate from the prod tunnel: a CI runner joining the prod tunnel would
# become a replica, and Cloudflare would send real visitors to it. The
# preview job runs cloudflared on the runner with this tunnel's token, so the
# origin is the k3d ingress on the runner's localhost.
resource "random_bytes" "demo_tunnel_secret" {
  count  = var.demo_domain == "" ? 0 : 1
  length = 32
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "demo" {
  count         = var.demo_domain == "" ? 0 : 1
  account_id    = var.account_id
  name          = "${var.name}-demo"
  config_src    = "cloudflare"
  tunnel_secret = random_bytes.demo_tunnel_secret[0].base64
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "demo" {
  count      = var.demo_domain == "" ? 0 : 1
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.demo[0].id

  config = {
    ingress = [
      {
        hostname = var.demo_domain
        service  = var.demo_origin_service
      },
      {
        service = "http_status:404"
      },
    ]
  }
}

resource "cloudflare_dns_record" "demo" {
  count   = var.demo_domain == "" ? 0 : 1
  zone_id = data.cloudflare_zone.this.zone_id
  name    = var.demo_domain
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.demo[0].id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
  comment = "LinkTrace demo (CI previews) via Cloudflare Tunnel (managed by linktrace-infra)"
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "demo" {
  count      = var.demo_domain == "" ? 0 : 1
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.demo[0].id
}

resource "aws_ssm_parameter" "demo_tunnel_token" {
  count       = var.demo_domain == "" ? 0 : 1
  name        = "${var.ssm_prefix}/cloudflare/demo_tunnel_token"
  description = "cloudflared token for the demo tunnel. Copied once into the app repo's CLOUDFLARE_DEMO_TUNNEL_TOKEN secret."
  type        = "SecureString"
  value       = data.cloudflare_zero_trust_tunnel_cloudflared_token.demo[0].token
}
