#!/usr/bin/env bash
# Thin wrapper around `terraform destroy` for any of the three cloud
# deploy targets — exists purely so the var-file flags don't have to be
# retyped/remembered each time, especially for paid resources meant to
# be torn down right after verification, not left running.
#
# Deliberately does NOT pass -auto-approve: destroy is the one
# operation in this whole effort where skipping the interactive "type
# yes" confirmation would be a real safety regression, not just
# friction. This stays a safe wrapper, not a one-command skip-the-
# confirmation tool.
#
# OCI/Azure are still single, flat environments (infra/terraform/<cloud>/).
# AWS was split into infra/terraform/aws/environments/{dev,staging,prod}/
# (each with its own S3-backed state — see that directory's own
# backend.tf), so it takes a second argument naming which one.
#
# Usage:
#   ./scripts/teardown-cloud.sh <oci|azure>
#   ./scripts/teardown-cloud.sh aws <dev|staging|prod>
#
# AWS prerequisite: that environment's backend must already be
# initialized (`terraform init -backend-config=../../backend.hcl` from
# inside it) — this script doesn't run init itself, since silently
# reinitializing a backend isn't something a teardown wrapper should do
# implicitly.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

cloud="${1:-}"
case "$cloud" in
  oci | azure)
    dir="infra/terraform/${cloud}"
    var_file_args=(-var-file=../shared.tfvars -var-file=terraform.tfvars)
    ;;
  aws)
    env="${2:-}"
    case "$env" in
      dev | staging | prod) ;;
      *)
        echo "Usage: $0 aws <dev|staging|prod>" >&2
        exit 1
        ;;
    esac
    dir="infra/terraform/aws/environments/${env}"
    var_file_args=(-var-file=../../../shared.tfvars -var-file=terraform.tfvars)
    ;;
  *)
    echo "Usage: $0 <oci|azure> | $0 aws <dev|staging|prod>" >&2
    exit 1
    ;;
esac

if [ ! -d "$dir" ]; then
  echo "No such directory: $dir" >&2
  exit 1
fi

cd "$dir"
terraform destroy "${var_file_args[@]}"
