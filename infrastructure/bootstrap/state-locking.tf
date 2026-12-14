resource "aws_dynamodb_table" "terraform_locks" {
  name         = "infraopsx-tf-locks"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.state.arn
  }

  tags = {
    Name        = "infraopsx-tf-locks"
    Project     = "InfraOpsX"
    Environment = "shared"
    ManagedBy   = "Terraform"
    Purpose     = "Terraform state locking"
  }
}

output "terraform_lock_table_name" {
  description = "DynamoDB table for Terraform state locking"
  value       = aws_dynamodb_table.terraform_locks.name
}
