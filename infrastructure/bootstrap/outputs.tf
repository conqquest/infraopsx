output "state_bucket_name" { value = aws_s3_bucket.state.bucket }
output "state_logs_bucket_name" { value = aws_s3_bucket.state_logs.bucket }
output "state_kms_key_arn" { value = aws_kms_key.state.arn }
output "github_oidc_provider_arn" { value = aws_iam_openid_connect_provider.github.arn }
output "github_deploy_role_arns" { value = { for environment, role in aws_iam_role.github_deploy : environment => role.arn } }
