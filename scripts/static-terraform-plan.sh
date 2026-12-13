#!/usr/bin/env bash
set -Eeuo pipefail

if (( $# != 1 )) || [[ ! "$1" =~ ^(dev|test|prod)$ ]]; then
  echo "Usage: $0 <dev|test|prod>" >&2
  exit 2
fi

environment="$1"
repository_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source_root="$repository_root/infrastructure/environments/$environment"
temp_root="$(mktemp -d "${TMPDIR:-/tmp}/infraopsx-static-plan.XXXXXX")"
trap 'rm -rf "$temp_root"' EXIT
plan_root="$temp_root/infrastructure/environments/$environment"
mkdir -p "$plan_root"
cp -a "$repository_root/infrastructure/modules" "$temp_root/infrastructure/modules"
cp "$source_root"/*.tf "$source_root/.terraform.lock.hcl" "$source_root/terraform.tfvars.example" "$plan_root/"

# A static plan must not need the configured S3 state backend or AWS identity.
# Rewrite only this disposable copy; the committed environment root is untouched.
python3 - "$plan_root/versions.tf" <<'PY'
from pathlib import Path
import re
import sys

versions = Path(sys.argv[1])
text = versions.read_text()
text, count = re.subn(r'\n  backend "s3" \{.*?\n  \}', '', text, count=1, flags=re.S)
if count != 1:
    raise SystemExit("Expected one S3 backend block in temporary Terraform root")
text = text.replace(
    '  region = var.region',
    '  region = var.region\n'
    '  skip_credentials_validation = true\n'
    '  skip_region_validation = true\n'
    '  skip_requesting_account_id = true\n'
    '  skip_metadata_api_check = true',
)
versions.write_text(text)
PY

plugin_args=()
if [[ -n "${TF_PLUGIN_DIR:-}" ]]; then
  plugin_args+=("-plugin-dir=$TF_PLUGIN_DIR")
fi
terraform -chdir="$plan_root" init -backend=false -input=false -no-color "${plugin_args[@]}"
plan_file="${RUNNER_TEMP:-/tmp}/infraopsx-${environment}.plan"
terraform -chdir="$plan_root" plan -refresh=false -input=false -no-color \
  -var-file=terraform.tfvars.example -out="$plan_file"
echo "Static, backend-free plan saved to $plan_file"
