resource "aws_ecr_repository" "this" {
  name                 = "${var.name}/${var.environment}/api"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false
  encryption_configuration {
    encryption_type = var.kms_key_arn == null ? "AES256" : "KMS"
    kms_key         = var.kms_key_arn
  }
  image_scanning_configuration { scan_on_push = true }
  tags = { Name = "${var.name}-${var.environment}-api", Environment = var.environment }
}

resource "aws_ecr_lifecycle_policy" "this" {
  repository = aws_ecr_repository.this.name
  policy = jsonencode({
    rules = [
      { rulePriority = 1, description = "Retain recent SHA-pinned images", selection = { tagStatus = "tagged", tagPrefixList = ["sha-"], countType = "imageCountMoreThan", countNumber = var.max_image_count }, action = { type = "expire" } },
      { rulePriority = 2, description = "Remove untagged images after 14 days", selection = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 14 }, action = { type = "expire" } }
    ]
  })
}
