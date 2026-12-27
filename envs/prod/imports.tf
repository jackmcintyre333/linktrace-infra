# Cloudflare zone settings first set in the dashboard. Creating them fails
# ("The zone setting already exists", code 1145), so Terraform adopts them.
# Import blocks are a no-op once the resource is in state; delete this file
# after the import has been applied. A zone ID is an identifier, not a secret.
locals {
  cloudflare_zone_id = "fd4eb81e3e994f6bac86870598ca7f9a" # linktrace.org
}

import {
  to = module.cloudflare[0].cloudflare_tiered_cache.this
  id = local.cloudflare_zone_id
}

import {
  to = module.cloudflare[0].cloudflare_zone_setting.browser_cache_ttl
  id = "${local.cloudflare_zone_id}/browser_cache_ttl"
}
