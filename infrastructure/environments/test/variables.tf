variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "availability_zones" {
  description = "Optional override for two AZs; defaults to <region>a and <region>b."
  type        = list(string)
  default     = []
}
variable "environment" {
  type    = string
  default = "test"
  validation {
    condition     = var.environment == "test"
    error_message = "This root manages only test."

  }
}
variable "app_image_uri" {
  type    = string
  default = null
}
variable "ami_id" {
  type = string
  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.ami_id))
    error_message = "ami_id must be a valid AWS AMI ID (ami-...)."
  }
}
variable "aws_account_id" {
  type = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}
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
}
variable "app_domain" {
  type    = string
  default = null
}
variable "enable_monitoring" {
  type    = bool
  default = true
}
