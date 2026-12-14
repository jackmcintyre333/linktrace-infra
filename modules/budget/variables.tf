variable "name" {
  type = string
}

variable "alert_email" {
  type      = string
  sensitive = true
}

variable "monthly_budget_usd" {
  type    = number
  default = 20
}

variable "anomaly_threshold_usd" {
  type    = number
  default = 5
}

variable "create_anomaly_monitor" {
  type    = bool
  default = true
}
