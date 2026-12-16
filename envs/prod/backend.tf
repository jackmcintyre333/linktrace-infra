terraform {
  backend "s3" {
    bucket       = "linktrace-tfstate-831665361266"
    key          = "prod/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}
