output "asg_name" {
  value = aws_autoscaling_group.node.name
}

output "node_role_name" {
  value = aws_iam_role.node.name
}

output "node_role_arn" {
  value = aws_iam_role.node.arn
}

output "launch_template_id" {
  value = aws_launch_template.node.id
}
