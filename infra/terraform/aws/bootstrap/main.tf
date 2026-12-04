# One-time setup for the dev/staging/prod environments' remote state
# (see ../environments/*/backend.tf). Run this yourself, once, by hand
# - never by CI, and essentially never touched again after the bucket/
# table exist.
#
# Why remote state at all, given every environment is destroyed at the
# end of every deploy run: it's about surviving a runner that crashes or
# times out *after* apply succeeds but *before* destroy runs. With only
# local, job-scoped state, that scenario leaves the created resources
# truly invisible to Terraform - no state file survives a dead runner.
# With state in S3, the next run (or a manual `terraform destroy` from a
# laptop, pointed at the same backend key) can still find and clean up
# exactly what's there. The DynamoDB table's locking also stops two runs
# against the same environment from racing each other.

# Random suffix, not any account-identifying string (account ID,
# tenancy name, etc.) - consistent with this project's existing rule
# against committing real account identifiers anywhere. S3 bucket names
# are globally unique across all of AWS, so *some* disambiguator is
# required; a random one reveals nothing about which account it belongs
# to.
resource "random_id" "state_bucket_suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "tfstate" {
  bucket = "claimfraud-tfstate-${random_id.state_bucket_suffix.hex}"

  tags = { Name = "claimfraud-tfstate" }
}

# Versioning - a bad apply/destroy overwriting state is recoverable by
# rolling back to a prior version, not just gone.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration {
    status = "Enabled"
  }
}

# State can contain sensitive values in plaintext (ocir_auth_token is
# marked sensitive in Terraform's own output redaction, but that
# redaction doesn't extend to the state file itself) - block all public
# access and encrypt at rest as a baseline, not an optional extra.
resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# PAY_PER_REQUEST, not provisioned capacity - this table's traffic is
# "one lock acquired/released per terraform apply/destroy/plan", not
# worth guessing a fixed read/write capacity for.
resource "aws_dynamodb_table" "tfstate_lock" {
  name         = "claimfraud-tfstate-lock"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  tags = { Name = "claimfraud-tfstate-lock" }
}
