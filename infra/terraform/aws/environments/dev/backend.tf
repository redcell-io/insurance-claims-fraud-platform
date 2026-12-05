# Partial backend configuration — Terraform backend blocks can't use
# variables/interpolation, so `bucket`/`dynamodb_table` (generated with
# a random suffix by ../../bootstrap/, not knowable until that's been
# run) are deliberately left out here and supplied at `terraform init`
# time instead, via -backend-config:
#
#   terraform init -backend-config=../../backend.hcl
#
# ../../backend.hcl is gitignored (see ../../.gitignore) — same reasoning
# as not committing real account identifiers anywhere else in this repo.
# ../../backend.hcl.example shows the format. In CI (once built), the same two values
# come from GitHub Secrets instead (see the planned .github/workflows/deploy.yml, DECISIONS.md #25).
#
# `key` is the one thing that's genuinely safe to commit and SHOULD be
# hardcoded per environment, not passed in — putting it directly in each
# environment's own file means there's no flag to get wrong or forget
# that could point a `dev` run at `staging`'s or `prod`'s state.
terraform {
  backend "s3" {
    key    = "aws/dev/terraform.tfstate"
    region = "us-east-1"
  }
}
