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

# Caching. Hashed /assets/ files are already cached at the edge by default
# (static extensions, origin sends immutable 1y). These two zone settings
# were first set in the dashboard; they are here so the code says so.

# Smart Tiered Cache (free): edge misses go to an upper-tier Cloudflare data
# centre, not the node, so only a few requests per asset ever reach the origin.
resource "cloudflare_tiered_cache" "this" {
  zone_id = data.cloudflare_zone.this.zone_id
  value   = "on"
}

# 0 = respect the origin's Cache-Control. nginx sets it per path (immutable
# assets, no-cache HTML); the default 4h override would cache no-cache files.
resource "cloudflare_zone_setting" "browser_cache_ttl" {
  zone_id    = data.cloudflare_zone.this.zone_id
  setting_id = "browser_cache_ttl"
  value      = 0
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

# The demo hostname is same-site with prod (a subdomain of the same zone)
# and serves code from pull requests that nobody has reviewed yet. Public,
# that page could set cookies for the prod site or send same-site requests
# to it. Cloudflare Access puts a login in front of it: only the listed
# emails can load anything from demo_domain.
resource "cloudflare_zero_trust_access_policy" "demo_owner" {
  count            = var.demo_domain == "" ? 0 : 1
  account_id       = var.account_id
  name             = "${var.name}-demo-owner"
  decision         = "allow"
  session_duration = "24h"
  include          = [for email in var.demo_access_emails : { email = { email = email } }]

  lifecycle {
    precondition {
      condition     = length(var.demo_access_emails) > 0
      error_message = "demo_domain is set, so demo_access_emails must list at least one email for its Access policy."
    }
  }
}

# CI reaches the demo through Access with a service token: the preview job's
# health check sends it, so it sees the app and not the login page.
resource "cloudflare_zero_trust_access_service_token" "demo_ci" {
  count      = var.demo_domain == "" ? 0 : 1
  account_id = var.account_id
  name       = "${var.name}-demo-ci"
}

resource "cloudflare_zero_trust_access_policy" "demo_ci" {
  count      = var.demo_domain == "" ? 0 : 1
  account_id = var.account_id
  name       = "${var.name}-demo-ci"
  decision   = "non_identity"
  include    = [{ service_token = { token_id = cloudflare_zero_trust_access_service_token.demo_ci[0].id } }]
}

resource "aws_ssm_parameter" "demo_access_client_id" {
  count       = var.demo_domain == "" ? 0 : 1
  name        = "${var.ssm_prefix}/cloudflare/demo_access_client_id"
  description = "Access service token id for the demo. Copied once into the app repo's CF_DEMO_ACCESS_CLIENT_ID secret."
  type        = "SecureString"
  value       = cloudflare_zero_trust_access_service_token.demo_ci[0].client_id
}

resource "aws_ssm_parameter" "demo_access_client_secret" {
  count       = var.demo_domain == "" ? 0 : 1
  name        = "${var.ssm_prefix}/cloudflare/demo_access_client_secret"
  description = "Access service token secret for the demo. Copied once into the app repo's CF_DEMO_ACCESS_CLIENT_SECRET secret."
  type        = "SecureString"
  value       = cloudflare_zero_trust_access_service_token.demo_ci[0].client_secret
}

resource "cloudflare_zero_trust_access_application" "demo" {
  count                = var.demo_domain == "" ? 0 : 1
  account_id           = var.account_id
  name                 = "${var.name}-demo"
  domain               = var.demo_domain
  type                 = "self_hosted"
  session_duration     = "24h"
  app_launcher_visible = false

  policies = [
    {
      id         = cloudflare_zero_trust_access_policy.demo_owner[0].id
      precedence = 1
    },
    {
      id         = cloudflare_zero_trust_access_policy.demo_ci[0].id
      precedence = 2
    },
  ]
}
