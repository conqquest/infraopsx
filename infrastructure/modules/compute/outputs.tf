output "load_balancer_arn" { value = aws_lb.this.arn }
output "load_balancer_dns_name" { value = aws_lb.this.dns_name }
output "load_balancer_url" {
  value = var.certificate_arn == null ? "http://${aws_lb.this.dns_name}" : (var.app_domain != null && var.app_domain != "" ? "https://${var.app_domain}" : "https://${aws_lb.this.dns_name}")
}
output "alb_logs_bucket_name" { value = aws_s3_bucket.alb_logs.bucket }
output "target_group_arn" { value = aws_lb_target_group.this.arn }
output "target_group_name" { value = aws_lb_target_group.this.name }
output "load_balancer_arn_suffix" { value = aws_lb.this.arn_suffix }
output "target_group_arn_suffix" { value = aws_lb_target_group.this.arn_suffix }
output "autoscaling_group_name" { value = aws_autoscaling_group.this.name }
output "launch_template_id" { value = aws_launch_template.this.id }
output "launch_template_version" { value = aws_launch_template.this.latest_version }
