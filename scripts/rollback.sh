#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/deploy-common.sh"

if (( $# < 1 || $# > 2 )); then
  echo "Usage: $0 <dev|test|prod> [target-lt-version|explicit-recovery-image-uri]" >&2
  exit 2
fi

environment="$1"
infra_validate_environment "$environment"
if [[ "$environment" == prod && "${PRODUCTION_DEPLOYMENT_APPROVED:-false}" != true ]]; then
  echo 'Production rollback requires the protected GitHub prod environment and PRODUCTION_DEPLOYMENT_APPROVED=true.' >&2
  exit 2
fi
infra_validate_prod_domain "$environment"

IFS=$'\t' read -r lt_id configured_version target_group desired min_size max_size target_min target_desired < <(infra_asg_info "$environment")
[[ -n "$lt_id" && -n "$target_group" ]] || { echo 'ASG must have a launch template and target group.' >&2; exit 1; }
infra_assert_no_active_refresh "$environment"

stable_lt_param="$(infra_stable_lt_parameter "$environment")"
previous_lt_param="$(infra_previous_lt_parameter "$environment")"
stable_image_param="$(infra_stable_image_parameter "$environment")"
previous_image_param="$(infra_previous_image_parameter "$environment")"

current_stable_lt="$(infra_get_parameter "$stable_lt_param")"
current_stable_image="$(infra_get_parameter "$stable_image_param")"
explicit=false

if (( $# == 2 )); then
  target_arg="$2"
  explicit=true
  if [[ "$target_arg" =~ ^[0-9]+$ ]]; then
    target_lt_version="$target_arg"
  else
    infra_validate_image "$target_arg"
    [[ "$(infra_image_environment "$target_arg")" == "$environment" ]] || {
      echo 'Recovery image belongs to a different environment.' >&2
      exit 2
    }
    source_version="${configured_version:-\$Latest}"
    target_lt_version="$(infra_create_lt_version_with_image "$lt_id" "$source_version" "$target_arg")"
  fi
else
  target_lt_version="$(infra_get_parameter "$previous_lt_param")"
  [[ -n "$target_lt_version" ]] || { echo 'No previous stable launch template version is recorded.' >&2; exit 1; }
fi

target_userdata="$(infra_lt_userdata_b64 "$lt_id" "$target_lt_version")"
target_image="$(infra_lt_extract_image "$target_userdata")"
[[ -n "$target_image" ]] || {
  echo "Launch template version $target_lt_version does not contain an embedded image digest." >&2
  exit 1
}
infra_validate_image "$target_image"
[[ "$(infra_image_environment "$target_image")" == "$environment" ]] || {
  echo 'Launch template recovery image belongs to a different environment.' >&2
  exit 2
}

infra_event 'rollback.started' "$environment" "target_lt=$target_lt_version target_image=$target_image current_lt=${configured_version:-none}"

# If ASG AutoRollback already restored the ASG launch template to target_lt_version,
# verify target and application health before starting an extra Instance Refresh.
if (( desired > 0 )) && [[ "$configured_version" == "$target_lt_version" ]]; then
  if infra_wait_for_target_health "$environment" "$target_group" "$desired" && \
     infra_validate_endpoint "$environment" "$target_image" "$target_group" "$desired"; then
    infra_event 'rollback.auto_rollback_verified' "$environment" "lt_version=$target_lt_version image=$target_image"
  else
    if ! infra_deploy_lt_version "$environment" "$lt_id" "$target_lt_version" "$target_image" "$target_group" "$desired" "$max_size" "$target_min" "$target_desired"; then
      infra_event 'rollback.validation_failed' "$environment" "target_lt=$target_lt_version target_image=$target_image"
      infra_record_history "$environment" 'rollback' "$target_lt_version" "$target_image" 'failed'
      exit 1
    fi
  fi
else
  if ! infra_deploy_lt_version "$environment" "$lt_id" "$target_lt_version" "$target_image" "$target_group" "$desired" "$max_size" "$target_min" "$target_desired"; then
    infra_event 'rollback.validation_failed' "$environment" "target_lt=$target_lt_version target_image=$target_image"
    infra_record_history "$environment" 'rollback' "$target_lt_version" "$target_image" 'failed'
    exit 1
  fi
fi

if [[ "$explicit" == false && -n "$current_stable_lt" && "$current_stable_lt" != "$target_lt_version" ]]; then
  infra_put_parameter "$previous_lt_param" "$current_stable_lt"
fi
if [[ "$explicit" == false && -n "$current_stable_image" && "$current_stable_image" != "$target_image" ]]; then
  infra_put_parameter "$previous_image_param" "$current_stable_image"
fi
infra_put_parameter "$stable_lt_param" "$target_lt_version"
infra_put_parameter "$stable_image_param" "$target_image"

infra_record_history "$environment" 'rollback' "$target_lt_version" "$target_image" 'succeeded'
infra_event 'rollback.completed' "$environment" "lt_version=$target_lt_version image=$target_image"
