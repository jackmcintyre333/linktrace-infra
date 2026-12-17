# Non-secret settings for prod. alert_email and Cloudflare IDs come from
# GitHub secrets/variables (TF_VAR_*), because this repo is public.
instance_type    = "t4g.small"
max_nodes        = 1
schedule_enabled = true

# Phase 2: set to your Cloudflare domain to create the tunnel, DNS record and
# Web Analytics site.
domain = "linktrace.org"
