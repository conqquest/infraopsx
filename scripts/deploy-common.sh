#!/usr/bin/env bash
set -Eeuo pipefail

readonly AWS_REGION="${AWS_REGION:-ap-south-1}"

infra_event() {
  local event="$1" environment="$2" detail="${3:-}"
  jq -cn --arg timestamp "$(date -u +%FT%TZ)" --arg event "$event" --arg environment "$environment" --arg detail "$detail" \
    '{timestamp:$timestamp,event:$event,environment:$environment,detail:$detail}' | tee -a "${DEPLOY_LOG_PATH:-/tmp/infraopsx-deploy.log}"
}

infra_validate_environment() {
  case "$1" in dev|test|prod) ;; *) echo 'Environment must be dev, test, or prod.' >&2; return 2 ;; esac
}

infra_validate_image() {
  [[ "$1" =~ ^[0-9]{12}\.dkr\.ecr\.ap-south-1\.amazonaws\.com/infraopsx/(dev|test|prod)/api@sha256:[0-9a-f]{64}$ ]] || {
    echo 'Image must be the environment ECR repository pinned by SHA-256 digest.' >&2
    return 2
  }
}

infra_parameter_name() { printf '/infraopsx/%s/app-image' "$1"; }
infra_stable_parameter_name() { printf '/infraopsx/%s/stable-image' "$1"; }
infra_previous_parameter_name() { printf '/infraopsx/%s/previous-stable-image' "$1"; }

infra_get_parameter() {
  aws ssm get-parameter --region "$AWS_REGION" --name "$1" --query 'Parameter.Value' --output text 2>/dev/null || true
}

infra_put_parameter() {
  aws ssm put-parameter --region "$AWS_REGION" --name "$1" --type String --overwrite --value "$2" >/dev/null
}

infra_asg_details() {
  local environment="$1" asg_name="infraopsx-${1}-app"
  aws autoscaling describe-auto-scaling-groups --region "$AWS_REGION" --auto-scaling-group-names "$asg_name" \
    --query 'AutoScalingGroups[0].[LaunchTemplate.LaunchTemplateId,LaunchTemplate.Version,TargetGroupARNs[0],DesiredCapacity]' --output text
}

infra_start_refresh() {
  local environment="$1" image_uri="$2" asg_name="infraopsx-${1}-app"
  local details launch_template_id configured_version target_group desired latest_version user_data new_version refresh_id status elapsed=0
  details="$(infra_asg_details "$environment")"
  [[ -n "$details" && "$details" != "None" ]] || { echo "ASG $asg_name was not found." >&2; return 1; }
  read -r launch_template_id configured_version target_group desired <<<"$details"
  [[ -n "$launch_template_id" && -n "$target_group" ]] || { echo 'ASG must have a launch template and target group.' >&2; return 1; }

  status="$(aws autoscaling describe-auto-scaling-groups --region "$AWS_REGION" --auto-scaling-group-names "$asg_name" --query 'AutoScalingGroups[0].Instances[0].LifecycleState' --output text)"
  local active_refresh
  active_refresh="$(aws autoscaling describe-instance-refreshes --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" --query 'InstanceRefreshes[?Status==`InProgress` || Status==`Pending`].InstanceRefreshId | [0]' --output text)"
  [[ "$active_refresh" == "None" || -z "$active_refresh" ]] || { echo "Instance refresh $active_refresh is already active." >&2; return 1; }

  latest_version="$(aws ec2 describe-launch-template-versions --region "$AWS_REGION" --launch-template-id "$launch_template_id" --versions '$Latest' --query 'LaunchTemplateVersions[0].VersionNumber' --output text)"
  user_data="$(aws ec2 describe-launch-template-versions --region "$AWS_REGION" --launch-template-id "$launch_template_id" --versions "$latest_version" --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData' --output text)"
  [[ -n "$user_data" && "$user_data" != "None" ]] || { echo 'Latest launch template version has no user data.' >&2; return 1; }
  local launch_template_data
  launch_template_data="$(jq -cn --arg value "$user_data" '{UserData:$value}')"
  new_version="$(aws ec2 create-launch-template-version --region "$AWS_REGION" --launch-template-id "$launch_template_id" --source-version "$latest_version" --version-description "InfraOpsX deployment ${image_uri##*@}" --launch-template-data "$launch_template_data" --query 'LaunchTemplateVersion.VersionNumber' --output text)"
  aws autoscaling update-auto-scaling-group --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
    --launch-template "LaunchTemplateId=$launch_template_id,Version=$new_version"
  refresh_id="$(aws autoscaling start-instance-refresh --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
    --preferences '{"MinHealthyPercentage":50,"InstanceWarmup":300,"SkipMatching":true,"AutoRollback":true}' \
    --query 'InstanceRefreshId' --output text)"
  infra_event 'instance_refresh.started' "$environment" "refresh=$refresh_id launch_template_version=$new_version"

  while (( elapsed < 1800 )); do
    status="$(aws autoscaling describe-instance-refreshes --region "$AWS_REGION" --auto-scaling-group-name "$asg_name" \
      --instance-refresh-ids "$refresh_id" --query 'InstanceRefreshes[0].Status' --output text)"
    case "$status" in
      Successful) break ;;
      Failed|Cancelled|RollbackFailed|RollbackSuccessful)
        infra_event 'instance_refresh.failed' "$environment" "refresh=$refresh_id status=$status"
        return 1
        ;;
      *) sleep 15; elapsed=$((elapsed + 15)) ;;
    esac
  done
  (( elapsed < 1800 )) || { infra_event 'instance_refresh.timeout' "$environment" "refresh=$refresh_id"; return 1; }

  local lb_name="infraopsx-${environment}-alb" lb_dns scheme api_url health_state healthy_count expected_version actual_version
  lb_dns="$(aws elbv2 describe-load-balancers --region "$AWS_REGION" --names "$lb_name" --query 'LoadBalancers[0].DNSName' --output text)"
  [[ -n "$lb_dns" && "$lb_dns" != "None" ]] || { echo "ALB $lb_name was not found." >&2; return 1; }
  scheme=http
  [[ "$environment" == prod ]] && scheme=https
  api_url="$scheme://$lb_dns"
  for _ in {1..30}; do
    if curl --fail --silent --show-error --max-time 10 "$api_url/ready" >/dev/null; then break; fi
    sleep 10
  done
  curl --fail --silent --show-error --max-time 10 "$api_url/ready" >/dev/null
  expected_version="${image_uri##*@}"
  actual_version="$(curl --fail --silent --show-error --max-time 10 "$api_url/version" | jq -er '.version')"
  [[ "$actual_version" == "$expected_version" ]] || { echo "Expected $expected_version; received $actual_version." >&2; return 1; }
  healthy_count="$(aws elbv2 describe-target-health --region "$AWS_REGION" --target-group-arn "$target_group" \
    --query 'length(TargetHealthDescriptions[?TargetHealth.State==`healthy`])' --output text)"
  [[ "$healthy_count" -ge "$desired" ]] || { echo "Expected $desired healthy targets; found $healthy_count." >&2; return 1; }
  infra_event 'deployment.healthy' "$environment" "image=$image_uri healthy_targets=$healthy_count url=$api_url"
}
