variable "region" {
  description = "AWS region for every LinkTrace resource."
  type        = string
  default     = "us-east-2"
}

variable "account_id" {
  description = "The LinkTrace workload account. Applying with credentials for any other account fails (guards against the AWS Academy sandbox and the management account)."
  type        = string
  default     = "831665361266"
}

variable "github_owner" {
  description = "GitHub user or organization that owns the repos."
  type        = string
  default     = "jackmcintyre333"
}

variable "infra_repo" {
  description = "Repository whose workflows may assume the CI roles."
  type        = string
  default     = "linktrace-infra"
}

variable "github_owner_id" {
  description = "Numeric ID of github_owner; GitHub puts it in the OIDC subject."
  type        = string
  default     = "131042229"
}

variable "infra_repo_id" {
  description = "Numeric ID of infra_repo; GitHub puts it in the OIDC subject."
  type        = string
  default     = "1496994308"
}

variable "allowed_instance_types" {
  description = "Instance types the apply role may launch. Anything bigger breaks the $20/month project cap."
  type        = list(string)
  default     = ["t4g.micro", "t4g.small"]
}

variable "max_volume_size_gb" {
  description = "Largest EBS volume the apply role may create."
  type        = number
  default     = 30
}

variable "app_repo" {
  description = "App repository whose load-test workflow may assume linktrace-ci-loadtest."
  type        = string
  default     = "LinkTrace"
}

variable "app_repo_id" {
  description = "Numeric ID of app_repo; GitHub puts it in the OIDC subject."
  type        = string
  default     = "1256074887"
}
