data "aws_elb_service_account" "main" {
  region = var.region
}

resource "aws_s3_bucket" "alb_logs" {
  #checkov:skip=CKV_AWS_18:Access log destination bucket does not log to itself.
  #checkov:skip=CKV_AWS_144:Single-region ALB access logs do not require cross-region replication.
  #checkov:skip=CKV_AWS_145:AWS ALB access log delivery requires SSE-S3 (AES256); SSE-KMS is unsupported by ELB log delivery.
  #checkov:skip=CKV2_AWS_62:ALB access log bucket does not require event notifications.
  bucket        = substr("${var.name}-${var.environment}-alb-logs-${var.aws_account_id}-${var.region}", 0, 63)
  force_destroy = var.environment != "prod"
  tags          = { Name = "${var.name}-${var.environment}-alb-logs", Environment = var.environment }
}

resource "aws_s3_bucket_versioning" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "alb_logs" {
  bucket                  = aws_s3_bucket.alb_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    id     = "expire-alb-access-logs"
    status = "Enabled"
    filter {}
    expiration { days = 14 }
    noncurrent_version_expiration { noncurrent_days = 7 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.alb_logs]
}

resource "aws_s3_bucket_policy" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.alb_logs.arn, "${aws_s3_bucket.alb_logs.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "AllowELBAccessLogs"
        Effect    = "Allow"
        Principal = { AWS = data.aws_elb_service_account.main.arn }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.alb_logs.arn}/alb/AWSLogs/${var.aws_account_id}/*"
      }
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.alb_logs]
}

resource "aws_lb" "this" {
  #checkov:skip=CKV2_AWS_28:AWS WAFv2 adds ~USD 18+/month across environments and is omitted for this academic task API; ALB drops invalid headers and supports alb_ingress_cidrs restriction.
  #checkov:skip=CKV2_AWS_20:Dev and Test permit HTTP when no ACM certificate exists; Prod enforces HTTPS and redirects HTTP 80 to 443.
  #checkov:skip=CKV_AWS_150:Deletion protection is enabled in prod and disabled in dev/test to permit clean demo teardown.
  name                       = substr("${var.name}-${var.environment}-alb", 0, 32)
  internal                   = false
  load_balancer_type         = "application"
  security_groups            = [var.alb_security_group_id]
  subnets                    = var.public_subnet_ids
  drop_invalid_header_fields = true
  enable_deletion_protection = var.environment == "prod"
  access_logs {
    bucket  = aws_s3_bucket.alb_logs.id
    prefix  = "alb"
    enabled = true
  }
  tags       = { Name = "${var.name}-${var.environment}-alb", Environment = var.environment }
  depends_on = [aws_s3_bucket_policy.alb_logs]
}

resource "aws_lb_target_group" "this" {
  #checkov:skip=CKV_AWS_378:TLS terminates at the public ALB; ALB-to-EC2 traffic stays on private subnets restricted to ALB SG port 3000.
  name        = substr("${var.name}-${var.environment}-api", 0, 32)
  port        = 3000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"
  health_check {
    enabled             = true
    path                = "/ready"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 20
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
  tags = { Name = "${var.name}-${var.environment}-api", Environment = var.environment }
}

resource "aws_lb_listener" "http" {
  #checkov:skip=CKV_AWS_2:Dev and Test serve HTTP for short-lived demos when certificate_arn is null; Prod redirects HTTP to HTTPS 443.
  #checkov:skip=CKV_AWS_103:Port 80 listener only forwards in Dev/Test when no ACM certificate is supplied; Prod HTTPS listener enforces ELBSecurityPolicy-TLS13-1-2-2021-06.
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
  dynamic "default_action" {
    for_each = var.certificate_arn == null ? [1] : []
    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.this.arn
    }
  }
  dynamic "default_action" {
    for_each = var.certificate_arn == null ? [] : [1]
    content {
      type = "redirect"
      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = var.certificate_arn == null ? 0 : 1
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_launch_template" "this" {
  name_prefix            = "${var.name}-${var.environment}-"
  tags                   = { Project = var.name, Environment = var.environment }
  image_id               = var.ami_id
  instance_type          = var.instance_type
  update_default_version = true
  user_data = base64encode(templatefile("${path.module}/templates/user-data.sh.tftpl", {
    region             = var.region
    environment        = var.environment
    app_image_uri      = var.app_image_uri == null ? "" : var.app_image_uri
    app_secret_arn     = var.app_secret_arn
    master_secret_arn  = var.master_secret_arn
    db_host            = var.db_host
    db_port            = var.db_port
    db_name            = var.db_name
    db_user            = var.db_user
    app_log_group_name = var.app_log_group_name
    image_registry     = split("/", var.ecr_repository_url)[0]
  }))
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      encrypted             = true
      kms_key_id            = var.kms_key_arn
      volume_type           = "gp3"
      delete_on_termination = true
    }
  }
  iam_instance_profile { name = var.instance_profile_name }
  vpc_security_group_ids = [var.app_security_group_id]
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }
  monitoring { enabled = true }
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-${var.environment}-app", Environment = var.environment, Project = var.name }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.name}-${var.environment}-app", Environment = var.environment }
  }
}

resource "aws_autoscaling_group" "this" {
  name                      = "${var.name}-${var.environment}-app"
  min_size                  = var.app_image_uri == null ? 0 : var.min_size
  desired_capacity          = var.app_image_uri == null ? 0 : var.desired_capacity
  max_size                  = var.max_size
  vpc_zone_identifier       = var.app_subnet_ids
  target_group_arns         = [aws_lb_target_group.this.arn]
  health_check_type         = "ELB"
  health_check_grace_period = var.health_check_grace_period
  default_instance_warmup   = 300
  wait_for_capacity_timeout = "10m"
  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100
      max_healthy_percentage = 200
      instance_warmup        = 300
      skip_matching          = true
      auto_rollback          = true
    }
  }
  lifecycle {
    ignore_changes = [desired_capacity, min_size, launch_template]
  }
  tag {
    key                 = "Environment"
    value               = var.environment
    propagate_at_launch = true
  }
  tag {
    key                 = "TargetMinSize"
    value               = tostring(var.min_size)
    propagate_at_launch = false
  }
  tag {
    key                 = "TargetDesiredCapacity"
    value               = tostring(var.desired_capacity)
    propagate_at_launch = false
  }
}
