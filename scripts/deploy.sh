#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/deploy-common.sh"

if (( $# != 2 )); then
  echo "Usage: $0 <dev|test|prod> <ECR-image-uri@sha256:digest>" >&2
  exit 2
fi
environment="$1"
image_uri="$2"
infra_validate_environment "$environment"
infra_validate_image "$image_uri"
if [[ "$environment" == prod && "${PRODUCTION_DEPLOYMENT_APPROVED:-false}" != true ]]; then
  echo 'Production deployment requires the protected GitHub prod environment and PRODUCTION_DEPLOYMENT_APPROVED=true.' >&2
  exit 2
fi

image_environment="${image_uri#*/infraopsx/}"
image_environment="${image_environment%%/*}"
[[ "$image_environment" == "$environment" ]] || { echo 'Image repository environment does not match deployment environment.' >&2; exit 2; }

current_parameter="$(infra_parameter_name "$environment")"
stable_parameter="$(infra_stable_parameter_name "$environment")"
previous_parameter="$(infra_previous_parameter_name "$environment")"
previous_image="$(infra_get_parameter "$current_parameter")"
[[ -n "$previous_image" && "$previous_image" != "None" ]] || { echo 'Current image parameter is missing; apply the infrastructure with an initial image first.' >&2; exit 1; }
infra_validate_image "$previous_image"
infra_event 'deployment.started' "$environment" "image=$image_uri previous=$previous_image"

infra_put_parameter "$current_parameter" "$image_uri"
if ! infra_start_refresh "$environment" "$image_uri"; then
  infra_event 'deployment.failed' "$environment" "image=$image_uri; restoring previous image"
  infra_put_parameter "$current_parameter" "$previous_image"
  if ! "$SCRIPT_DIR/rollback.sh" "$environment" "$previous_image"; then
    infra_event 'rollback.failed' "$environment" "recovery_image=$previous_image; manual intervention required"
    exit 1
  fi
  infra_event 'deployment.rolled_back' "$environment" "failed_image=$image_uri restored_image=$previous_image"
  exit 1
fi

stable_image="$(infra_get_parameter "$stable_parameter")"
if [[ -n "$stable_image" && "$stable_image" != "None" && "$stable_image" != "$image_uri" ]]; then
  infra_put_parameter "$previous_parameter" "$stable_image"
fi
infra_put_parameter "$stable_parameter" "$image_uri"
infra_event 'deployment.completed' "$environment" "image=$image_uri"
