variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "aws_profile" {
  type        = string
  description = "Named AWS CLI profile to authenticate as — same profile used everywhere else in infra/terraform/aws, no default so this can't silently fall back to the account's default credentials."
}
