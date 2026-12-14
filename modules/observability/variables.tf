variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "asg_name" {
  type = string
}

variable "alert_email" {
  type      = string
  sensitive = true
}

variable "log_group_prefix" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 7
}
