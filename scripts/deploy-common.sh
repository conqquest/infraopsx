#!/usr/bin/env bash
set -Eeuo pipefail

readonly AWS_REGION="${AWS_REGION:-ap-south-1}"
readonly DEPLOY_POLL_INTERVAL="${DEPLOY_POLL_INTERVAL:-15}"
readonly HEALTH_POLL_INTERVAL="${HEALTH_POLL_INTERVAL:-10}"
readonly REFRESH_TIMEOUT_SECONDS="${REFRESH_TIMEOUT_SECONDS:-1800}"
readonly TARGET_HEALTH_ATTEMPTS="${TARGET_HEALTH_ATTEMPTS:-60}"
readonly ENDPOINT_HEALTH_ATTEMPTS="${ENDPOINT_HEALTH_ATTEMPTS:-30}"

infra_event() {
  local event="$1" environment="$2" detail="${3:-}"
  jq -cn --arg timestamp "$(date -u +%FT%TZ)" --arg event "$event" --arg environment "$environment" --arg detail "$detail" \
    '{timestamp:$timestamp,event:$event,environment:$environment,detail:$detail}' | tee -a "${DEPLOY_LOG_PATH:-/tmp/infraopsx-deploy.log}"
}

infra_validate_environment() {
  case "$1" in dev|test|prod) ;; *) echo 'Environment must be dev, test, or prod.' >&2; return 2 ;; esac
}

infra_validate_image() {
  local image_uri="$1"
  [[ "$image_uri" =~ ^[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/infraopsx/(dev|test|prod)/api@sha256:[0-9a-f]{64}$ ]] || {
    echo 'Image must be an environment ECR repository pinned by SHA-256 digest.' >&2
    return 2
  }
  [[ "$image_uri" == *".dkr.ecr.${AWS_REGION}.amazonaws.com/"* ]] || {
    echo "Image registry region must match AWS_REGION (${AWS_REGION})." >&2
    return 2
  }
}

infra_image_environment() {
  local tail="${1#*/infraopsx/}"
  printf '%s' "${tail%%/*}"
}

infra_validate_prod_domain() {
  local environment="$1" domain="${APP_DOMAIN:-}"
  if [[ "$environment" != prod ]]; then
    return 0
  fi
  if [[ -z "$domain" || ! "$domain" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
    infra_event 'deployment.blocked' "$environment" 'Missing or invalid APP_DOMAIN for strict production HTTPS validation'
    echo 'Production HTTPS validation is blocked: configure APP_DOMAIN matching the ACM certificate SAN (never disable TLS verification).' >&2
    return 2
  fi
}

infra_stable_lt_parameter() { printf '/infraopsx/%s/stable-lt-version' "$1"; }
infra_previous_lt_parameter() { printf '/infraopsx/%s/previous-stable-lt-version' "$1"; }
infra_stable_image_parameter() { printf '/infraopsx/%s/stable-image' "$1"; }
infra_previous_image_parameter() { printf '/infraopsx/%s/previous-stable-image' "$1"; }
infra_history_parameter() { printf '/infraopsx/%s/deployment-history' "$1"; }

infra_get_parameter() {
  local value
  value="$(aws ssm get-parameter --region "$AWS_REGION" --name "$1" --query 'Parameter.Value' --output text 2>/dev/null || true)"
  if [[ "$value" == "None" ]]; then
    value=""
  fi
  printf '%s' "$value"
}

infra_put_parameter() {
  aws ssm put-parameter --region "$AWS_REGION" --name "$1" --type String --overwrite --value "$2" >/dev/null
}

infra_record_history() {
  local environment="$1" action="$2" lt_version="$3" image_uri="$4" status="$5"
  local param existing updated
  param="$(infra_history_parameter "$environment")"
  existing="$(infra_get_parameter "$param")"
  if [[ -z "$existing" ]] || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$existing"; then
    existing='[]'
  fi
  updated="$(jq -cn \
    --argjson current "$existing" \
    --arg timestamp "$(date -u +%FT%TZ)" \
    --arg action "$action" \
    --arg lt_version "$lt_version" \
    --arg image_uri "$image_uri" \
    --arg image_digest "${image_uri##*@}" \
    --arg status "$status" \
    '($current + [{timestamp:$timestamp,action:$action,lt_version:$lt_version,image_digest:$image_digest,image_uri:$image_uri,status:$status}])[-10:]')"
  infra_put_parameter "$param" "$updated"
}

infra_asg_info() {
  local environment="$1" asg_name="infraopsx-${1}-app"
  local default_min=1 default_desired=1
  if [[ "$environment" == prod ]]; then
    default_min=2
    default_desired=2
  fi
  local json
  json="$(aws autoscaling describe-auto-scaling-groups --region "$AWS_REGION" --auto-scaling-group-names "$asg_name" --output json)"
  jq -er --argjson dmin "$default_min" --argjson ddes "$default_desired" '
    (.AutoScalingGroups[0] // error("ASG not found")) as $g |
    [
      ($g.LaunchTemplate.LaunchTemplateId // ""),
      ($g.LaunchTemplate.Version // ""),
      ($g.TargetGroupARNs[0] // ""),
      ($g.DesiredCapacity // 0),
      ($g.MinSize // 0),
      ($g.MaxSize // 0),
      (([$g.Tags[]? | select(.Key == "TargetMinSize") | .Value | tonumber][0]) // $dmin),
      (([$g.Tags[]? | select(.Key == "TargetDesiredCapacity") | .Value | tonumber][0]) // $ddes)
    ] | @tsv
  ' <<<"$json"
}

infra_assert_no_active_refresh() {
  local environment="$1" asg_name="infraopsx-${1}-app" active_refresh
  active_refresh="$(aws autoscaling describe-instance-refreshes --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
    --query 'InstanceRefreshes[?Status==`InProgress` || Status==`Pending`].InstanceRefreshId | [0]' --output text)" || return 1
  [[ -z "$active_refresh" || "$active_refresh" == "None" ]] || {
    echo "Instance refresh $active_refresh is already active on $asg_name." >&2
    return 1
  }
}

infra_lt_userdata_b64() {
  local lt_id="$1" lt_version="$2" user_data
  user_data="$(aws ec2 describe-launch-template-versions --region "$AWS_REGION" --launch-template-id "$lt_id" --versions "$lt_version" \
    --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData' --output text)"
  [[ -n "$user_data" && "$user_data" != "None" ]] || {
    echo "Launch template $lt_id version $lt_version has no UserData." >&2
    return 1
  }
  printf '%s' "$user_data"
}

infra_lt_extract_image() {
  local user_data_b64="$1" decoded
  decoded="$(printf '%s' "$user_data_b64" | base64 -d)"
  printf '%s\n' "$decoded" | sed -n "s/^IMAGE_URI='\([^']*\)'$/\1/p" | head -n 1
}

infra_lt_render_userdata() {
  local user_data_b64="$1" new_image_uri="$2" decoded updated
  decoded="$(printf '%s' "$user_data_b64" | base64 -d)"
  grep -q "^IMAGE_URI='[^']*'" <<<"$decoded" || {
    echo 'Launch template UserData is missing IMAGE_URI assignment.' >&2
    return 1
  }
  updated="$(awk -v img="$new_image_uri" '
    BEGIN { replaced = 0 }
    /^IMAGE_URI='\''[^'\'']*'\''$/ && replaced == 0 {
      print "IMAGE_URI='\''" img "'\''"
      replaced = 1
      next
    }
    { print }
    END { if (replaced == 0) exit 1 }
  ' <<<"$decoded")"
  grep -qxF "IMAGE_URI='${new_image_uri}'" <<<"$updated" || {
    echo 'Failed to embed immutable IMAGE_URI into Launch Template UserData.' >&2
    return 1
  }
  printf '%s\n' "$updated" | base64 | tr -d '\n'
}

infra_create_lt_version_with_image() {
  local lt_id="$1" source_version="$2" image_uri="$3"
  local base_userdata updated_userdata launch_template_data
  base_userdata="$(infra_lt_userdata_b64 "$lt_id" "$source_version")"
  updated_userdata="$(infra_lt_render_userdata "$base_userdata" "$image_uri")"
  launch_template_data="$(jq -cn --arg value "$updated_userdata" '{UserData:$value}')"
  aws ec2 create-launch-template-version --region "$AWS_REGION" --launch-template-id "$lt_id" \
    --source-version "$source_version" \
    --version-description "InfraOpsX ${image_uri##*@}" \
    --launch-template-data "$launch_template_data" \
    --query 'LaunchTemplateVersion.VersionNumber' --output text
}

infra_resolve_api_url() {
  local environment="$1"
  if [[ "$environment" == prod ]]; then
    infra_validate_prod_domain "$environment"
    printf 'https://%s' "$APP_DOMAIN"
    return 0
  fi
  if [[ -n "${APP_DOMAIN:-}" ]]; then
    printf 'https://%s' "$APP_DOMAIN"
    return 0
  fi
  local lb_name="infraopsx-${environment}-alb" lb_dns
  lb_dns="$(aws elbv2 describe-load-balancers --region "$AWS_REGION" --names "$lb_name" --query 'LoadBalancers[0].DNSName' --output text)"
  [[ -n "$lb_dns" && "$lb_dns" != "None" ]] || { echo "ALB $lb_name was not found." >&2; return 1; }
  printf 'http://%s' "$lb_dns"
}

infra_wait_for_target_health() {
  local environment="$1" target_group="$2" desired="$3"
  local attempt=0 healthy_count=0
  while (( attempt < TARGET_HEALTH_ATTEMPTS )); do
    healthy_count="$(aws elbv2 describe-target-health --region "$AWS_REGION" --target-group-arn "$target_group" \
      --query 'length(TargetHealthDescriptions[?TargetHealth.State==`healthy`])' --output text)"
    if [[ "$healthy_count" =~ ^[0-9]+$ ]] && (( healthy_count >= desired )); then
      return 0
    fi
    attempt=$((attempt + 1))
    (( HEALTH_POLL_INTERVAL > 0 )) && sleep "$HEALTH_POLL_INTERVAL"
  done
  echo "Timed out waiting for $desired healthy ALB targets in $environment (found $healthy_count)." >&2
  return 1
}

infra_validate_endpoint() {
  local environment="$1" expected_image_uri="$2" target_group="$3" desired="$4"
  local api_url healthy_count expected_version actual_version ready_body attempt=0
  healthy_count="$(aws elbv2 describe-target-health --region "$AWS_REGION" --target-group-arn "$target_group" \
    --query 'length(TargetHealthDescriptions[?TargetHealth.State==`healthy`])' --output text)" || return 1
  [[ "$healthy_count" =~ ^[0-9]+$ ]] && (( healthy_count >= desired )) || {
    echo "Expected at least $desired healthy targets; found ${healthy_count:-0}." >&2
    return 1
  }

  api_url="$(infra_resolve_api_url "$environment")" || return 1
  while (( attempt < ENDPOINT_HEALTH_ATTEMPTS )); do
    if ready_body="$(curl --fail --silent --show-error --max-time 10 "$api_url/ready" 2>/dev/null)" && \
      jq -e '.status == "ready"' >/dev/null 2>&1 <<<"$ready_body"; then
      break
    fi
    attempt=$((attempt + 1))
    (( HEALTH_POLL_INTERVAL > 0 )) && sleep "$HEALTH_POLL_INTERVAL"
  done

  ready_body="$(curl --fail --silent --show-error --max-time 10 "$api_url/ready")" || return 1
  jq -e '.status == "ready"' >/dev/null <<<"$ready_body" || {
    echo "Application readiness endpoint did not return status=ready at $api_url/ready." >&2
    return 1
  }

  expected_version="${expected_image_uri##*@}"
  actual_version="$(curl --fail --silent --show-error --max-time 10 "$api_url/version" | jq -er '.version')" || return 1
  [[ "$actual_version" == "$expected_version" ]] || {
    echo "Version mismatch at $api_url/version: expected $expected_version, received $actual_version." >&2
    return 1
  }

  infra_event 'deployment.healthy' "$environment" "image=$expected_image_uri healthy_targets=$healthy_count url=$api_url"
}

infra_deploy_lt_version() {
  local environment="$1" lt_id="$2" target_lt_version="$3" target_image_uri="$4" \
    target_group="$5" desired="$6" max_size="$7" target_min="$8" target_desired="$9"
  local asg_name="infraopsx-${environment}-app" refresh_id status elapsed=0 prefs

  infra_assert_no_active_refresh "$environment" || return 1

  if (( desired == 0 )); then
    aws autoscaling update-auto-scaling-group --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
      --launch-template "LaunchTemplateId=$lt_id,Version=$target_lt_version" \
      --min-size "$target_min" --desired-capacity "$target_desired" || return 1
    infra_event 'asg.scaled_from_zero' "$environment" "lt_version=$target_lt_version min=$target_min desired=$target_desired"
    infra_wait_for_target_health "$environment" "$target_group" "$target_desired" || return 1
    infra_validate_endpoint "$environment" "$target_image_uri" "$target_group" "$target_desired" || return 1
    return 0
  fi

  aws autoscaling update-auto-scaling-group --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
    --launch-template "LaunchTemplateId=$lt_id,Version=$target_lt_version" || return 1

  if (( max_size >= desired * 2 )); then
    prefs='{"MinHealthyPercentage":100,"MaxHealthyPercentage":200,"InstanceWarmup":300,"SkipMatching":true,"AutoRollback":true}'
  else
    prefs='{"MinHealthyPercentage":50,"InstanceWarmup":300,"SkipMatching":true,"AutoRollback":true}'
  fi

  refresh_id="$(aws autoscaling start-instance-refresh --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
    --preferences "$prefs" --query 'InstanceRefreshId' --output text)" || return 1
  infra_event 'instance_refresh.started' "$environment" "refresh=$refresh_id launch_template_version=$target_lt_version"

  while (( elapsed < REFRESH_TIMEOUT_SECONDS )); do
    status="$(aws autoscaling describe-instance-refreshes --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
      --instance-refresh-ids "$refresh_id" --query 'InstanceRefreshes[0].Status' --output text)" || return 1
    case "$status" in
      Successful) break ;;
      Failed|Cancelled|RollbackFailed|RollbackSuccessful)
        infra_event 'instance_refresh.failed' "$environment" "refresh=$refresh_id status=$status"
        return 1
        ;;
      *)
        (( DEPLOY_POLL_INTERVAL > 0 )) && sleep "$DEPLOY_POLL_INTERVAL"
        elapsed=$((elapsed + DEPLOY_POLL_INTERVAL + 1))
        ;;
    esac
  done
  (( elapsed < REFRESH_TIMEOUT_SECONDS )) || {
    infra_event 'instance_refresh.timeout' "$environment" "refresh=$refresh_id"
    return 1
  }

  infra_validate_endpoint "$environment" "$target_image_uri" "$target_group" "$desired" || return 1
}
