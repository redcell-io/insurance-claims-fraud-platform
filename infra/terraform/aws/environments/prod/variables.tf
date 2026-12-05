# --- AWS auth/placement (provider-level, not forwarded into the module) ---

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "aws_profile" {
  type        = string
  description = "Named AWS CLI profile to authenticate as (see ../../README.md \"Prerequisites\") — no default, must be set explicitly so this can never silently fall back to the account's default credentials."
}

# --- Everything below is forwarded into the aws-single-instance module
# (see main.tf) — declared here too because -var-file populates
# variables on the root module being applied (this environment
# directory), not the child module directly. Same names/defaults/
# descriptions as the module's own variables.tf; kept in sync by hand
# since Terraform has no native "re-export a module's variables" — a
# small, deliberate duplication cost for the explicitness of a separate
# directory per environment (see DECISIONS.md). ---

variable "ssh_public_key" {
  type        = string
  description = "Public key (contents, not a path). AWS has no direct metadata-injection mechanism like OCI/Azure — this gets wrapped in an aws_key_pair resource instead (see the module's compute.tf)."
}

variable "ssh_allowed_cidr" {
  type        = string
  description = "CIDR allowed to SSH in (port 22). Restrict this to your own IP/32 — never leave it 0.0.0.0/0."
}

variable "rest_allowed_cidr" {
  type        = string
  description = "CIDR allowed to reach the claims-gateway REST API (:8080). 0.0.0.0/0 is the point of a public demo, but narrow it if this is ever more than a throwaway."
  default     = "0.0.0.0/0"
}

variable "prometheus_allowed_cidr" {
  type        = string
  description = "CIDR allowed to reach the Prometheus UI (:9090). No auth on that UI at all, so — unlike rest_allowed_cidr — this defaults to being wide open too, but should usually be narrowed to your own IP."
  default     = "0.0.0.0/0"
}

variable "console_allowed_cidr" {
  type        = string
  description = "CIDR allowed to reach the separate API test console's port (:8090), co-located on this same instance. No auth on it either — restrict to your own IP."
  default     = "0.0.0.0/0"
}

variable "display_name_prefix" {
  type        = string
  description = "No default — set this environment's own value in terraform.tfvars (e.g. \"claimsfraud-dev\") so resource names never collide with staging/prod."
}

variable "common_tags" {
  type        = map(string)
  default     = {}
  description = "Applied automatically to every taggable resource via the provider's default_tags block above. See ../../shared.tfvars.example. Consider adding Environment = \"dev\" here on top of the shared tags."
}

variable "instance_type" {
  type        = string
  default     = "t3.medium"
  description = "x86_64, 4GB — deliberately NOT the free-tier t2.micro/t3.micro (1GB). A real, paid instance, ephemeral rather than persistent: tear it down after each use (by hand today; the planned deploy workflow will automate it, see DECISIONS.md #25)."
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "subnet_cidr" {
  type    = string
  default = "10.0.1.0/24"
}

variable "availability_zone" {
  type        = string
  default     = "us-east-1a"
  description = "Pinned explicitly — not every AZ in a region supports every instance type. If aws_region changes, pick a matching AZ for it too."
}

variable "ocir_region_key" {
  type        = string
  description = "OCIR region key for the image registry host, e.g. iad (us-ashburn-1), ord (us-chicago-1). Forms <ocir_region_key>.ocir.io."
}

variable "ocir_namespace" {
  type        = string
  description = "Tenancy's object storage namespace (OCIR images live at <region>.ocir.io/<namespace>/...)."
}

variable "ocir_username" {
  type        = string
  description = "OCIR login username, formatted <namespace>/<oci-username> (or <namespace>/oracleidentitycloudservice/<username> for federated/IDCS users)."
}

variable "ocir_auth_token" {
  type        = string
  sensitive   = true
  description = "OCI auth token used as the OCIR login password. Embedded in plaintext into the instance's user_data — same accepted demo-grade tradeoff as the other two clouds' copy of this variable."
}
