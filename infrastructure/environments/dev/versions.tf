terraform {
  required_version = ">= 1.10.0"
  required_providers {
    aws    = { source = "hashicorp/aws", version = ">= 5.0, < 7.0" }
    random = { source = "hashicorp/random", version = ">= 3.6, < 4.0" }
  }
  backend "s3" {
    key            = "infraopsx/dev/terraform.tfstate"
    region         = "ap-south-1"
    encrypt        = true
    use_lockfile   = true
    dynamodb_table = "infraopsx-tf-locks"
  }
}
provider "aws" {
  region = var.region
  default_tags { tags = { Project = "InfraOpsX", Environment = var.environment, ManagedBy = "Terraform" } }
}

# Atlantis automated PR planning demonstration
