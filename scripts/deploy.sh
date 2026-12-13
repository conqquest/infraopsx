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
infra_validate_prod_domain "$environment"

image_environment="$(infra_image_environment "$image_uri")"
[[ "$image_environment" == "$environment" ]] || {
  echo 'Image repository environment does not match deployment environment.' >&2
  exit 2
}

IFS=$'\t' read -r lt_id configured_version target_group desired min_size max_size target_min target_desired < <(infra_asg_info "$environment")
[[ -n "$lt_id" && -n "$target_group" ]] || { echo 'ASG must have a launch template and target group.' >&2; exit 1; }
infra_assert_no_active_refresh "$environment"

source_version="$configured_version"
if [[ -z "$source_version" ]]; then
  source_version='$Latest'
fi
current_userdata="$(infra_lt_userdata_b64 "$lt_id" "$source_version")"
previous_image="$(infra_lt_extract_image "$current_userdata")"

stable_lt_param="$(infra_stable_lt_parameter "$environment")"
previous_lt_param="$(infra_previous_lt_parameter "$environment")"
stable_image_param="$(infra_stable_image_parameter "$environment")"
previous_image_param="$(infra_previous_image_parameter "$environment")"

stable_lt="$(infra_get_parameter "$stable_lt_param")"
stable_image="$(infra_get_parameter "$stable_image_param")"
rollback_lt_version="${stable_lt:-$configured_version}"

new_lt_version="$(infra_create_lt_version_with_image "$lt_id" "$source_version" "$image_uri")"
infra_event 'deployment.started' "$environment" "lt_version=$new_lt_version image=$image_uri previous_lt=$rollback_lt_version"

if ! infra_deploy_lt_version "$environment" "$lt_id" "$new_lt_version" "$image_uri" "$target_group" "$desired" "$max_size" "$target_min" "$target_desired"; then
  infra_event 'deployment.failed' "$environment" "lt_version=$new_lt_version image=$image_uri; initiating rollback"
  infra_record_history "$environment" 'deploy' "$new_lt_version" "$image_uri" 'failed'

  if (( desired == 0 )); then
    aws autoscaling update-auto-scaling-group --region "$AWS_REGION" --auto-scaling-group-name "infraopsx-${environment}-app" \
      --launch-template "LaunchTemplateId=$lt_id,Version=${configured_version:-1}" \
      --min-size 0 --desired-capacity 0
    infra_event 'deployment.rolled_back' "$environment" "restored_capacity=0 lt_version=${configured_version:-1}"
    exit 1
  fi

  if [[ -z "$rollback_lt_version" ]]; then
    infra_event 'rollback.failed' "$environment" 'No previous launch template version available for rollback'
    exit 1
  fi

  if ! "$SCRIPT_DIR/rollback.sh" "$environment" "$rollback_lt_version"; then
    infra_event 'rollback.failed' "$environment" "recovery_lt=$rollback_lt_version; manual intervention required"
    exit 1
  fi
  infra_event 'deployment.rolled_back' "$environment" "failed_lt=$new_lt_version restored_lt=$rollback_lt_version"
  exit 1
fi

if [[ -n "$stable_lt" && "$stable_lt" != "$new_lt_version" ]]; then
  infra_put_parameter "$previous_lt_param" "$stable_lt"
elif [[ -n "$configured_version" && "$configured_version" != "$new_lt_version" && -n "$previous_image" ]]; then
  infra_put_parameter "$previous_lt_param" "$configured_version"
fi
infra_put_parameter "$stable_lt_param" "$new_lt_version"

if [[ -n "$stable_image" && "$stable_image" != "$image_uri" ]]; then
  infra_put_parameter "$previous_image_param" "$stable_image"
elif [[ -n "$previous_image" && "$previous_image" != "$image_uri" ]]; then
  infra_put_parameter "$previous_image_param" "$previous_image"
fi
infra_put_parameter "$stable_image_param" "$image_uri"

infra_record_history "$environment" 'deploy' "$new_lt_version" "$image_uri" 'succeeded'
infra_event 'deployment.completed' "$environment" "lt_version=$new_lt_version image=$image_uri"
