resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-${var.environment}-db"
  subnet_ids = var.subnet_ids
  tags       = { Name = "${var.name}-${var.environment}-db", Environment = var.environment }
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name}-${var.environment}-pg-"
  family      = "postgres${split(".", var.engine_version)[0]}"
  description = "Enforce TLS and DDL/slow-query audit logging for ${var.name}-${var.environment}"

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  parameter {
    name  = "log_statement"
    value = "ddl"
  }

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  lifecycle {
    create_before_destroy = true
  }

  tags = { Name = "${var.name}-${var.environment}-pg", Environment = var.environment }
}

resource "aws_db_instance" "this" {
  #checkov:skip=CKV_AWS_157:Multi-AZ is enabled in prod; disabled in dev/test to halve non-production RDS cost.
  #checkov:skip=CKV_AWS_293:Deletion protection is enabled in prod; disabled in dev/test to permit clean demo teardown.
  #checkov:skip=CKV_AWS_118:Enhanced Monitoring OS metrics omitted to avoid recurring CloudWatch custom metric charges; standard RDS metrics remain enabled.
  #checkov:skip=CKV_AWS_161:Application uses least-privilege Secrets Manager credentials and rds.force_ssl=1 rather than short-lived IAM DB token auth.
  identifier                      = "${var.name}-${var.environment}-postgres"
  engine                          = "postgres"
  engine_version                  = var.engine_version
  instance_class                  = var.instance_class
  parameter_group_name            = aws_db_parameter_group.this.name
  allocated_storage               = 20
  max_allocated_storage           = 100
  storage_type                    = "gp3"
  storage_encrypted               = true
  kms_key_id                      = var.kms_key_arn
  db_name                         = var.database_name
  username                        = var.master_username
  manage_master_user_password     = true
  port                            = 5432
  db_subnet_group_name            = aws_db_subnet_group.this.name
  vpc_security_group_ids          = [var.security_group_id]
  publicly_accessible             = false
  multi_az                        = var.multi_az
  backup_retention_period         = var.backup_retention_days
  deletion_protection             = var.deletion_protection
  copy_tags_to_snapshot           = true
  auto_minor_version_upgrade      = true
  apply_immediately               = false
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]
  performance_insights_enabled    = var.environment == "prod"
  performance_insights_kms_key_id = var.environment == "prod" ? var.kms_key_arn : null
  skip_final_snapshot             = false
  final_snapshot_identifier       = "${var.name}-${var.environment}-final-${random_id.final_snapshot.hex}"
  tags                            = { Name = "${var.name}-${var.environment}-postgres", Environment = var.environment }
}

resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "random_password" "application" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "application" {
  #checkov:skip=CKV2_AWS_57:Automatic rotation Lambda inside VPC is deferred for academic cost/complexity bounds; secret is a 40-char CSPRNG value.
  name                    = "/${var.name}/${var.environment}/database/application"
  recovery_window_in_days = var.environment == "prod" ? 30 : 7
  kms_key_id              = var.kms_key_arn
  tags                    = { Name = "${var.name}-${var.environment}-application-db", Environment = var.environment }
}

resource "aws_secretsmanager_secret_version" "application" {
  secret_id = aws_secretsmanager_secret.application.id
  secret_string = jsonencode({
    engine   = "postgres"
    username = "infraopsx_app"
    password = random_password.application.result
    host     = aws_db_instance.this.address
    port     = aws_db_instance.this.port
    dbname   = aws_db_instance.this.db_name
  })
}
