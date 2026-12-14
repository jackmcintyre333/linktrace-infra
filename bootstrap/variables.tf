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
