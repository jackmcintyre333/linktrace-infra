provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project      = "linktrace"
      env          = "prod"
      "managed-by" = "terraform"
      repo         = "linktrace-infra"
    }
  }
}

# Reads CLOUDFLARE_API_TOKEN from the environment. Nothing Cloudflare is
# created until var.domain is set (Phase 2).
provider "cloudflare" {}
