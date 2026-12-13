resource "aws_security_group" "alb" {
  name        = "${var.name}-${var.environment}-alb"
  description = "Public HTTP and HTTPS ingress to the application load balancer"
  vpc_id      = var.vpc_id
  egress      = []
  tags        = { Name = "${var.name}-${var.environment}-alb", Environment = var.environment }
}

resource "aws_security_group" "app" {
  name        = "${var.name}-${var.environment}-app"
  description = "Application traffic only from the load balancer"
  vpc_id      = var.vpc_id
  egress      = []
  tags        = { Name = "${var.name}-${var.environment}-app", Environment = var.environment }
}

resource "aws_security_group" "database" {
  name        = "${var.name}-${var.environment}-database"
  description = "PostgreSQL ingress from application instances only"
  vpc_id      = var.vpc_id
  egress      = []
  tags        = { Name = "${var.name}-${var.environment}-database", Environment = var.environment }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  for_each          = toset(var.alb_ingress_cidrs)
  security_group_id = aws_security_group.alb.id
  description       = "Public HTTP"
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  for_each          = toset(var.alb_ingress_cidrs)
  security_group_id = aws_security_group.alb.id
  description       = "Public HTTPS"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "ALB health checks and application requests"
  referenced_security_group_id = aws_security_group.app.id
  from_port                    = 3000
  to_port                      = 3000
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "Node API traffic only from the load balancer"
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = 3000
  to_port                      = 3000
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "app_outbound" {
  security_group_id = aws_security_group.app.id
  description       = "ECR, Secrets Manager and database through private routes"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_vpc_security_group_ingress_rule" "database_from_app" {
  security_group_id            = aws_security_group.database.id
  description                  = "PostgreSQL from application instances only"
  referenced_security_group_id = aws_security_group.app.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
}

resource "aws_kms_key" "database" {
  description             = "${var.name} ${var.environment} RDS encryption key"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = { Name = "${var.name}-${var.environment}-rds", Environment = var.environment }
}

resource "aws_kms_alias" "database" {
  name          = "alias/${var.name}-${var.environment}-rds"
  target_key_id = aws_kms_key.database.key_id
}

resource "aws_iam_role" "instance" {
  name = "${var.name}-${var.environment}-ec2"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17",
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }]
  })
  tags = { Project = var.name, Environment = var.environment }
}

resource "aws_iam_instance_profile" "instance" {
  name = "${var.name}-${var.environment}-ec2"
  role = aws_iam_role.instance.name
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "logs" {
  name = "write-application-logs"
  role = aws_iam_role.instance.id
  policy = jsonencode({
    Version   = "2012-10-17",
    Statement = [{ Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"], Resource = "arn:aws:logs:*:*:log-group:${var.app_log_group_name}:*" }]
  })
}
