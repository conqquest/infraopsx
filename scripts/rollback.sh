#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/deploy-common.sh"

if (( $# < 1 || $# > 2 )); then
  echo "Usage: $0 <dev|test|prod> [explicit-recovery-image-uri]" >&2
  exit 2
fi
environment="$1"
infra_validate_environment "$environment"
if [[ "$environment" == prod && "${PRODUCTION_DEPLOYMENT_APPROVED:-false}" != true ]]; then
  echo 'Production rollback requires the protected GitHub prod environment and PRODUCTION_DEPLOYMENT_APPROVED=true.' >&2
  exit 2
fi

current_parameter="$(infra_parameter_name "$environment")"
stable_parameter="$(infra_stable_parameter_name "$environment")"
previous_parameter="$(infra_previous_parameter_name "$environment")"
current_image="$(infra_get_parameter "$current_parameter")"
explicit=false
if (( $# == 2 )); then
  target_image="$2"
  explicit=true
else
  target_image="$(infra_get_parameter "$previous_parameter")"
fi
[[ -n "$target_image" && "$target_image" != "None" ]] || { echo 'No previous stable image is recorded.' >&2; exit 1; }
infra_validate_image "$target_image"
image_environment="${target_image#*/infraopsx/}"
image_environment="${image_environment%%/*}"
[[ "$image_environment" == "$environment" ]] || { echo 'Recovery image belongs to a different environment.' >&2; exit 2; }

infra_event 'rollback.started' "$environment" "target=$target_image current=$current_image"
infra_put_parameter "$current_parameter" "$target_image"
if ! infra_start_refresh "$environment" "$target_image"; then
  infra_event 'rollback.validation_failed' "$environment" "target=$target_image"
  exit 1
fi

if [[ "$explicit" == true ]]; then
  infra_put_parameter "$stable_parameter" "$target_image"
else
  infra_put_parameter "$previous_parameter" "$current_image"
  infra_put_parameter "$stable_parameter" "$target_image"
fi
infra_event 'rollback.completed' "$environment" "image=$target_image"
