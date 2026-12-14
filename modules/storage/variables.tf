variable "name" {
  type = string
}

variable "availability_zone" {
  type = string
}

variable "data_volume_size_gb" {
  type    = number
  default = 10
}

variable "snapshot_retain_count" {
  type    = number
  default = 4
}

variable "backup_retention_days" {
  type    = number
  default = 14
}

variable "permissions_boundary_arn" {
  type = string
}
