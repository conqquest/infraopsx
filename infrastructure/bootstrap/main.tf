resource "aws_kms_key" "state" {
  description             = "InfraOpsX Terraform remote state encryption key"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableAccountRootAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      }
    ]
  })
  tags = { Name = "infraopsx-terraform-state" }
}

resource "aws_kms_alias" "state" {
  name          = "alias/infraopsx-terraform-state"
  target_key_id = aws_kms_key.state.key_id
}

resource "aws_s3_bucket" "state_logs" {
  #checkov:skip=CKV_AWS_18:Access log destination bucket does not log to itself.
  #checkov:skip=CKV_AWS_144:Single-region academic state access logs do not require cross-region replication.
  #checkov:skip=CKV_AWS_145:S3 Server Access Logging requires SSE-S3 (AES256) rather than SSE-KMS.
  #checkov:skip=CKV2_AWS_62:State access log bucket does not require event notifications.
  bucket = "${var.state_bucket_name}-logs"
  tags   = { Name = "infraopsx-terraform-state-logs" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state_logs" {
  bucket = aws_s3_bucket.state_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state_logs" {
  bucket                  = aws_s3_bucket.state_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state_logs" {
  bucket = aws_s3_bucket.state_logs.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_versioning" "state_logs" {
  bucket = aws_s3_bucket.state_logs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_lifecycle_configuration" "state_logs" {
  bucket = aws_s3_bucket.state_logs.id
  rule {
    id     = "expire-state-access-logs"
    status = "Enabled"
    filter {}
    expiration { days = 30 }
    noncurrent_version_expiration { noncurrent_days = 7 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.state_logs]
}

resource "aws_s3_bucket_policy" "state_logs" {
  bucket = aws_s3_bucket.state_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.state_logs.arn, "${aws_s3_bucket.state_logs.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "AllowS3ServerAccessLogs"
        Effect    = "Allow"
        Principal = { Service = "logging.s3.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.state_logs.arn}/state-access/*"
        Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
      }
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.state_logs]
}

resource "aws_s3_bucket" "state" {
  #checkov:skip=CKV_AWS_144:Single-region ap-south-1 state bucket; versioning, KMS, and access logging protect state without cross-region replication cost.
  #checkov:skip=CKV2_AWS_62:Event notifications are unnecessary when S3 access logging is enabled.
  bucket = var.state_bucket_name
  lifecycle { prevent_destroy = true }
  tags = { Name = "infraopsx-terraform-state" }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_logging" "state" {
  bucket        = aws_s3_bucket.state.id
  target_bucket = aws_s3_bucket.state_logs.id
  target_prefix = "state-access/"
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "retain-recent-noncurrent-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      newer_noncurrent_versions = 10
      noncurrent_days           = 90
    }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.state]
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_policy" "state_tls_only" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version   = "2012-10-17",
    Statement = [{ Sid = "DenyInsecureTransport", Effect = "Deny", Principal = "*", Action = "s3:*", Resource = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"], Condition = { Bool = { "aws:SecureTransport" = "false" } } }]
  })
  depends_on = [aws_s3_bucket_public_access_block.state]
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  environment_roles        = toset(["dev", "test", "prod"])
  github_oidc_provider_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : var.existing_github_oidc_provider_arn
  github_repository_slug   = var.github_repository != null ? var.github_repository : "${var.github_owner}/${var.github_repo}"
}

resource "aws_iam_role" "github_deploy" {
  for_each = local.environment_roles
  name     = "infraopsx-github-${each.key}-deploy"
  lifecycle {
    precondition {
      condition     = var.github_repository != null || (var.github_owner != null && var.github_owner != "")
      error_message = "Set github_owner (or github_repository) in bootstrap.tfvars."
    }
  }
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect    = "Allow",
      Principal = { Federated = local.github_oidc_provider_arn },
      Action    = "sts:AssumeRoleWithWebIdentity",
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub" = "repo:${coalesce(var.github_oidc_repository_subject, local.github_repository_slug)}:environment:${each.key}"
        }
      }
    }]
  })
  tags = { Project = "InfraOpsX", Environment = each.key }
}

resource "aws_iam_role_policy" "github_deploy" {
  for_each = aws_iam_role.github_deploy
  name     = "publish-image-and-rollout"
  role     = each.value.id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchGetImage", "ecr:BatchCheckLayerAvailability", "ecr:CompleteLayerUpload", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart", "ecr:DescribeImages"], Resource = "arn:aws:ecr:${var.region}:${data.aws_caller_identity.current.account_id}:repository/infraopsx/${each.key}/api" },
      { Effect = "Allow", Action = ["ssm:GetParameter", "ssm:PutParameter"], Resource = ["arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/infraopsx/${each.key}/stable-lt-version", "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/infraopsx/${each.key}/previous-stable-lt-version", "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/infraopsx/${each.key}/stable-image", "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/infraopsx/${each.key}/previous-stable-image", "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/infraopsx/${each.key}/deployment-history"] },
      { Effect = "Allow", Action = ["autoscaling:DescribeAutoScalingGroups", "autoscaling:DescribeInstanceRefreshes", "ec2:DescribeLaunchTemplateVersions", "ec2:DescribeLaunchTemplates", "ec2:DescribeInstances", "elasticloadbalancing:DescribeLoadBalancers", "elasticloadbalancing:DescribeTargetGroups", "elasticloadbalancing:DescribeTargetHealth"], Resource = "*" },
      { Effect = "Allow", Action = ["autoscaling:UpdateAutoScalingGroup", "autoscaling:StartInstanceRefresh"], Resource = "arn:aws:autoscaling:${var.region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/infraopsx-${each.key}-app" },
      { Effect = "Allow", Action = ["ec2:CreateLaunchTemplateVersion"], Resource = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:launch-template/*", Condition = { StringEquals = { "ec2:ResourceTag/Project" = ["infraopsx", "InfraOpsX"], "ec2:ResourceTag/Environment" = each.key } } },
      { Effect = "Allow", Action = ["iam:PassRole"], Resource = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/infraopsx-${each.key}-ec2", Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } } }
    ]
  })
}
