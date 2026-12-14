variable "name" {
  type    = string
  default = "infraopsx"
}
variable "environment" { type = string }
variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "ami_id" { type = string }
variable "aws_account_id" { type = string }
variable "vpc_cidr" { type = string }
variable "availability_zones" { type = list(string) }
variable "public_subnet_cidrs" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }
variable "database_subnet_cidrs" { type = list(string) }
variable "nat_gateway_count" {
  type    = number
  default = 1
}
variable "alb_ingress_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}
variable "app_image_uri" {
  description = "Optional initial ECR image URI pinned by SHA-256 digest; leave null for Stage 1 infrastructure provisioning."
  type        = string
  default     = null
  validation {
    condition     = var.app_image_uri == null || can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/.+@sha256:[0-9a-f]{64}$", var.app_image_uri))
    error_message = "app_image_uri must be null or a private ECR image pinned by SHA-256 digest."

  }
}
variable "app_instance_type" { type = string }
variable "app_min_size" { type = number }
variable "app_desired_capacity" { type = number }
variable "app_max_size" { type = number }
variable "db_instance_class" { type = string }
variable "db_multi_az" { type = bool }
variable "db_backup_retention_days" { type = number }
variable "db_deletion_protection" { type = bool }
variable "db_engine_version" {
  type    = string
  default = "16.16"
}
variable "log_retention_days" { type = number }
variable "alarm_email" {
  type    = string
  default = null
}
variable "alb_5xx_threshold" {
  type    = number
  default = 5
}
variable "cpu_threshold" {
  type    = number
  default = 75
}
variable "alb_certificate_arn" {
  type    = string
  default = null
}
variable "app_domain" {
  type    = string
  default = null
}
variable "enable_monitoring" {
  description = "Provision CloudWatch dashboard, alarms, and SNS topic."
  type        = bool
  default     = true
}
