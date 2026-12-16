# Bootstrap creates the state bucket, so its very first apply runs on local
# state. The README "Bootstrap" runbook moves this file aside for that first
# apply, then puts it back and runs `terraform init -migrate-state`.
terraform {
  backend "s3" {
    bucket       = "linktrace-tfstate-831665361266"
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}
