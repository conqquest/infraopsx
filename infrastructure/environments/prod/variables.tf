variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "environment" {
  type    = string
  default = "prod"
  validation {
    condition     = var.environment == "prod"
    error_message = "This root manages only prod."

  }
}
variable "app_image_uri" {
  type    = string
  default = null
}
variable "ami_id" { type = string }
variable "aws_account_id" { type = string }
variable "alarm_email" {
  type    = string
  default = null
}
variable "alb_ingress_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}
variable "alb_certificate_arn" {
  type    = string
  default = null
  validation {
    condition     = var.alb_certificate_arn != null && var.alb_certificate_arn != ""
    error_message = "Production requires an ACM certificate ARN so the ALB uses HTTPS."

  }
}
variable "app_domain" {
  type    = string
  default = null
  validation {
    condition     = var.app_domain != null && var.app_domain != "" && can(regex("^[a-z0-9.-]+\\.[a-z]{2,}$", var.app_domain))
    error_message = "Production requires a custom DNS app_domain matching the ACM certificate for strict HTTPS validation."
  }
}
