variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "state_bucket_name" {
  type = string
  validation {
    condition     = length(var.state_bucket_name) >= 3 && length(var.state_bucket_name) <= 58 && can(regex("^[a-z0-9][a-z0-9.-]+[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be a globally unique, lowercase S3 bucket name (3 to 58 characters so the -logs suffix fits within 63 characters)."
  }
}
variable "github_owner" {
  description = "GitHub organization or username owning the repository."
  type        = string
  default     = null
  validation {
    condition     = var.github_owner == null || can(regex("^[A-Za-z0-9_.-]+$", var.github_owner))
    error_message = "github_owner must be a valid GitHub organization or username."
  }
}
variable "github_repo" {
  description = "GitHub repository name."
  type        = string
  default     = "infraopsx"
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "github_repo must be a valid GitHub repository name."
  }
}
variable "github_repository" {
  description = "Optional combined owner/name override; if null, github_owner/github_repo is used."
  type        = string
  default     = null
  validation {
    condition     = var.github_repository == null || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use the exact owner/repository name."
  }
}
variable "create_github_oidc_provider" {
  description = "Set false and provide existing_github_oidc_provider_arn if the AWS account already has a GitHub OIDC provider."
  type        = bool
  default     = true
}
variable "existing_github_oidc_provider_arn" {
  type    = string
  default = null
  validation {
    condition     = var.create_github_oidc_provider || (var.existing_github_oidc_provider_arn != null && can(regex("^arn:aws:iam::[0-9]{12}:oidc-provider/token\\.actions\\.githubusercontent\\.com$", var.existing_github_oidc_provider_arn)))
    error_message = "Provide existing_github_oidc_provider_arn when create_github_oidc_provider is false."
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "InfraOpsX", ManagedBy = "Terraform" }
  }
}

data "aws_caller_identity" "current" {}

variable "github_oidc_repository_subject" {
  description = "Immutable GitHub repository identity for OIDC trust"
  type        = string
  default     = null
}
