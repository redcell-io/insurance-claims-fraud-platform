# Provider *requirement* only - no provider block here. A child module
# doesn't configure providers itself; it inherits the "aws" provider
# (region, profile/credentials) from whichever root module calls it -
# each of infra/terraform/aws/environments/{dev,staging,prod}/ configures
# that themselves, since region/profile genuinely can differ per
# environment even though nothing here does yet (DECISIONS.md's
# "explicitly out of scope" note on per-environment infra differentiation).
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
