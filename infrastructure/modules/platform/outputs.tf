output "api_url" { value = module.compute.load_balancer_url }
output "ecr_repository_url" { value = module.registry.repository_url }
output "autoscaling_group_name" { value = module.compute.autoscaling_group_name }
output "launch_template_id" { value = module.compute.launch_template_id }
output "application_log_group_name" { value = aws_cloudwatch_log_group.application.name }
output "alarm_topic_arn" { value = module.monitoring.alarm_topic_arn }
output "database_endpoint" { value = module.database.address }
output "database_secret_arn" { value = module.database.application_secret_arn }
