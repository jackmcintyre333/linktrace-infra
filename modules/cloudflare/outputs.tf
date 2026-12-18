output "tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.this.id
}

output "url" {
  value = "https://${var.domain}"
}

output "demo_url" {
  value = var.demo_domain == "" ? null : "https://${var.demo_domain}"
}
