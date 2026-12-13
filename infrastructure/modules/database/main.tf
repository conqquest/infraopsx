resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-${var.environment}-db"
  subnet_ids = var.subnet_ids
  tags       = { Name = "${var.name}-${var.environment}-db", Environment = var.environment }
}

resource "aws_db_instance" "this" {
  identifier                      = "${var.name}-${var.environment}-postgres"
  engine                          = "postgres"
  engine_version                  = var.engine_version
  instance_class                  = var.instance_class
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
