# Deliberately NO backend block - this config's own state stays local
# (plain terraform.tfstate, gitignored), creating the chicken-and-egg
# problem of "a backend needing a backend" rather than solving it. This
# is run once, by hand, and essentially never touched again after the
# bucket/table exist - not worth remote-stating itself.
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}
