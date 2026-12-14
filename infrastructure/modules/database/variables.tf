variable "name" { type = string }
variable "environment" { type = string }
variable "subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }
variable "kms_key_arn" { type = string }
variable "instance_class" { type = string }
variable "multi_az" { type = bool }
variable "backup_retention_days" { type = number }
variable "deletion_protection" { type = bool }
variable "database_name" {
  type    = string
  default = "infraopsx"
}
variable "master_username" {
  type    = string
  default = "infraopsx_admin"
}
variable "engine_version" {
  type    = string
  default = "16.16"
}
