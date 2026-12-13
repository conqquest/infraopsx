variable "region" {
  type    = string
  default = "ap-south-1"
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
}
variable "app_domain" {
  type    = string
  default = null
}
