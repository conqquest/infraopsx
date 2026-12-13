output "api_url" { value = module.platform.api_url }
output "ecr_repository_url" { value = module.platform.ecr_repository_url }
output "autoscaling_group_name" { value = module.platform.autoscaling_group_name }
output "launch_template_id" { value = module.platform.launch_template_id }
output "application_log_group_name" { value = module.platform.application_log_group_name }
output "alarm_topic_arn" { value = module.platform.alarm_topic_arn }
