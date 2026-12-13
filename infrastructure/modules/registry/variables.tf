variable "name" { type = string }
variable "environment" { type = string }
variable "kms_key_arn" {
  type    = string
  default = null
}
variable "max_image_count" {
  type    = number
  default = 20
}
