variable "name" { type = string }
variable "environment" { type = string }
variable "region" { type = string }
variable "log_retention_days" { type = number }
variable "alarm_email" {
  type    = string
  default = null
}
variable "load_balancer_arn_suffix" { type = string }
variable "target_group_arn_suffix" { type = string }
variable "autoscaling_group_name" { type = string }
variable "database_identifier" { type = string }
variable "alb_5xx_threshold" {
  type    = number
  default = 5
}
variable "cpu_threshold" {
  type    = number
  default = 75
}
