output "alb_security_group_id" { value = aws_security_group.alb.id }
output "app_security_group_id" { value = aws_security_group.app.id }
output "database_security_group_id" { value = aws_security_group.database.id }
output "instance_role_name" { value = aws_iam_role.instance.name }
output "instance_profile_name" { value = aws_iam_instance_profile.instance.name }
output "database_kms_key_arn" { value = aws_kms_key.database.arn }
