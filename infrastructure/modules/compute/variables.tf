variable "name" { type = string }
variable "environment" { type = string }
variable "region" { type = string }
variable "aws_account_id" { type = string }
variable "ami_id" { type = string }
variable "vpc_id" { type = string }
variable "public_subnet_ids" { type = list(string) }
variable "app_subnet_ids" { type = list(string) }
variable "alb_security_group_id" { type = string }
variable "app_security_group_id" { type = string }
variable "instance_profile_name" { type = string }
variable "instance_type" { type = string }
variable "min_size" { type = number }
variable "desired_capacity" { type = number }
variable "max_size" { type = number }
variable "health_check_grace_period" {
  type    = number
  default = 600
}
variable "app_log_group_name" { type = string }
variable "app_image_uri" {
  description = "Optional initial immutable ECR image URI pinned by SHA-256 digest; leave null during Stage 1 bootstrap."
  type        = string
  default     = null
}
variable "kms_key_arn" { type = string }
variable "app_secret_arn" { type = string }
variable "master_secret_arn" { type = string }
variable "db_host" { type = string }
variable "db_name" { type = string }
variable "db_port" { type = number }
variable "db_user" {
  type    = string
  default = "infraopsx_app"
}
variable "certificate_arn" {
  type    = string
  default = null
}
variable "app_domain" {
  description = "Custom DNS hostname matching certificate_arn for production HTTPS validation."
  type        = string
  default     = null
}
variable "ecr_repository_url" { type = string }
