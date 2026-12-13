variable "name" {
  type = string
}
variable "environment" {
  type = string
}
variable "region" {
  type = string
}
variable "aws_account_id" {
  type = string
}
variable "vpc_id" {
  type = string
}
variable "alb_ingress_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
  validation {
    condition     = length(var.alb_ingress_cidrs) > 0 && alltrue([for cidr in var.alb_ingress_cidrs : can(cidrhost(cidr, 0))])
    error_message = "Provide valid restricted CIDR ranges for the public ALB."

  }
}
variable "app_log_group_name" {
  type = string
}
