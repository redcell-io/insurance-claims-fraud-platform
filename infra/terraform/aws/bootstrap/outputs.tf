output "state_bucket_name" {
  value       = aws_s3_bucket.tfstate.bucket
  description = "Paste this into ../backend.hcl (and the GitHub Secret AWS_TF_STATE_BUCKET for the planned .github/workflows/deploy.yml) as the 'bucket' value."
}

output "lock_table_name" {
  value       = aws_dynamodb_table.tfstate_lock.name
  description = "Same as state_bucket_name, but for ../backend.hcl's/the GitHub Secret's 'dynamodb_table' value. Fixed/predictable (not randomly suffixed), but output here anyway for copy-paste convenience."
}
