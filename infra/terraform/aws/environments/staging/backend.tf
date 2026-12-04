# Partial backend configuration — see dev/backend.tf for the full
# explanation. Same bucket/dynamodb_table as every other environment
# (supplied via -backend-config, not here); only `key` differs, and
# differs on purpose — this is what keeps a `staging` run from ever
# being able to touch `dev`'s or `prod`'s state.
terraform {
  backend "s3" {
    key    = "aws/staging/terraform.tfstate"
    region = "us-east-1"
  }
}
