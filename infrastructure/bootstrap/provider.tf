variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "state_bucket_name" {
  type = string
  validation {
    condition     = length(var.state_bucket_name) >= 3 && length(var.state_bucket_name) <= 63 && can(regex("^[a-z0-9][a-z0-9.-]+[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be a globally unique, lowercase S3 bucket name."
  }
}
variable "github_repository" {
  description = "GitHub repository in exact owner/name form; never use a wildcard here."
  type        = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use the exact owner/repository name."
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "InfraOpsX", ManagedBy = "Terraform" }
  }
}

data "aws_caller_identity" "current" {}
