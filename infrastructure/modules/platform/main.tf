locals {
  app_log_group_name = "/infraopsx/${var.environment}/application"
}

resource "aws_kms_key" "database" {
  description             = "${var.name} ${var.environment} infrastructure and database encryption key"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableAccountRootAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${var.aws_account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid    = "AllowAutoScalingServiceLinkedRole"
        Effect = "Allow"

        Principal = {
          AWS = "arn:aws:iam::${var.aws_account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
        }

        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ]

        Resource = "*"
      },
      {
        Sid    = "AllowAutoScalingCreateGrant"
        Effect = "Allow"

        Principal = {
          AWS = "arn:aws:iam::${var.aws_account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
        }

        Action   = "kms:CreateGrant"
        Resource = "*"

        Condition = {
          Bool = {
            "kms:GrantIsForAWSResource" = true
          }
        }
      },
      {
        Sid       = "AllowCloudWatchLogsEncryption"
        Effect    = "Allow"
        Principal = { Service = "logs.${var.region}.amazonaws.com" }
        Action    = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
        Resource  = "*"
        Condition = {
          ArnLike = {
            "kms:EncryptionContext:aws:logs:arn" = "arn:aws:logs:${var.region}:${var.aws_account_id}:log-group:/${var.name}/${var.environment}/*"
          }
        }
      },
      {
        Sid       = "AllowCloudWatchAlarmsSNSEncryption"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource  = "*"
      }
    ]
  })
  tags = { Name = "${var.name}-${var.environment}-rds", Environment = var.environment }
}

resource "aws_kms_alias" "database" {
  name          = "alias/${var.name}-${var.environment}-rds"
  target_key_id = aws_kms_key.database.key_id
}

resource "aws_cloudwatch_log_group" "application" {
  #checkov:skip=CKV_AWS_338:Bounded 7/14/30-day retention prevents excessive demo log storage cost.
  name              = local.app_log_group_name
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.database.arn
  tags              = { Project = var.name, Environment = var.environment }
}

module "network" {
  source                = "../network"
  name                  = var.name
  environment           = var.environment
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  public_subnet_cidrs   = var.public_subnet_cidrs
  app_subnet_cidrs      = var.app_subnet_cidrs
  database_subnet_cidrs = var.database_subnet_cidrs
  kms_key_arn           = aws_kms_key.database.arn
  log_retention_days    = var.log_retention_days
  nat_gateway_count     = var.nat_gateway_count
}

module "security" {
  source             = "../security"
  name               = var.name
  environment        = var.environment
  region             = var.region
  aws_account_id     = var.aws_account_id
  vpc_id             = module.network.vpc_id
  alb_ingress_cidrs  = var.alb_ingress_cidrs
  app_log_group_name = local.app_log_group_name
}

module "registry" {
  source      = "../registry"
  name        = var.name
  environment = var.environment
  kms_key_arn = aws_kms_key.database.arn
}

module "database" {
  source                = "../database"
  name                  = var.name
  environment           = var.environment
  subnet_ids            = module.network.database_subnet_ids
  security_group_id     = module.security.database_security_group_id
  kms_key_arn           = aws_kms_key.database.arn
  instance_class        = var.db_instance_class
  multi_az              = var.db_multi_az
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.db_deletion_protection
  engine_version        = var.db_engine_version
}

resource "aws_iam_role_policy" "instance_runtime" {
  name = "application-runtime-access"
  role = module.security.instance_role_name
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"], Resource = module.registry.repository_arn },
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = [module.database.application_secret_arn, module.database.master_secret_arn] },
      { Effect = "Allow", Action = ["kms:Decrypt"], Resource = aws_kms_key.database.arn }
    ]
  })
}

module "monitoring" {
  count                    = var.enable_monitoring ? 1 : 0
  source                   = "../monitoring"
  name                     = var.name
  environment              = var.environment
  region                   = var.region
  kms_key_arn              = aws_kms_key.database.arn
  alarm_email              = var.alarm_email
  load_balancer_arn_suffix = module.compute.load_balancer_arn_suffix
  target_group_arn_suffix  = module.compute.target_group_arn_suffix
  autoscaling_group_name   = module.compute.autoscaling_group_name
  database_identifier      = module.database.identifier
  alb_5xx_threshold        = var.alb_5xx_threshold
  cpu_threshold            = var.cpu_threshold
}

module "compute" {
  source                = "../compute"
  name                  = var.name
  environment           = var.environment
  region                = var.region
  aws_account_id        = var.aws_account_id
  ami_id                = var.ami_id
  vpc_id                = module.network.vpc_id
  public_subnet_ids     = module.network.public_subnet_ids
  app_subnet_ids        = module.network.app_subnet_ids
  alb_security_group_id = module.security.alb_security_group_id
  app_security_group_id = module.security.app_security_group_id
  instance_profile_name = module.security.instance_profile_name
  instance_type         = var.app_instance_type
  min_size              = var.app_min_size
  desired_capacity      = var.app_desired_capacity
  max_size              = var.app_max_size
  app_log_group_name    = local.app_log_group_name
  app_image_uri         = var.app_image_uri
  kms_key_arn           = aws_kms_key.database.arn
  app_secret_arn        = module.database.application_secret_arn
  master_secret_arn     = module.database.master_secret_arn
  db_host               = module.database.address
  db_name               = module.database.database_name
  db_port               = module.database.port
  certificate_arn       = var.alb_certificate_arn
  app_domain            = var.app_domain
  ecr_repository_url    = module.registry.repository_url
  depends_on            = [aws_cloudwatch_log_group.application]
}
