output "data_volume_id" {
  value = aws_ebs_volume.data.id
}

output "data_volume_arn" {
  value = aws_ebs_volume.data.arn
}

output "backup_bucket_name" {
  value = aws_s3_bucket.backups.bucket
}

output "backup_bucket_arn" {
  value = aws_s3_bucket.backups.arn
}
