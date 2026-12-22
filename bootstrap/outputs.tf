output "state_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.apply.arn
}

output "workload_boundary_arn" {
  value = aws_iam_policy.workload_boundary.arn
}

output "uptime_role_arn" {
  value = aws_iam_role.uptime.arn
}

output "loadtest_role_arn" {
  value = aws_iam_role.loadtest.arn
}
