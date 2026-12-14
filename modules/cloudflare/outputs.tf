output "tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.this.id
}

output "url" {
  value = "https://${var.domain}"
}
