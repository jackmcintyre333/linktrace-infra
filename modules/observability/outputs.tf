output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "containers_log_group" {
  value = aws_cloudwatch_log_group.containers.name
}

output "host_log_group" {
  value = aws_cloudwatch_log_group.host.name
}
