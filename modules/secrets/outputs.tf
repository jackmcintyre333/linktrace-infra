output "parameter_names" {
  value = concat([for p in aws_ssm_parameter.secure : p.name], [aws_ssm_parameter.ansible_ref.name])
}
