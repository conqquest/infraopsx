resource "aws_sns_topic" "alarms" {
  name              = "${var.name}-${var.environment}-alarms"
  kms_master_key_id = var.kms_key_arn
  tags              = { Project = var.name, Environment = var.environment }
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email == null || var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  alarm_name          = "${var.name}-${var.environment}-alb-5xx"
  alarm_description   = "ALB returned at least the configured 5XX count for two periods."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.alb_5xx_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { LoadBalancer = var.load_balancer_arn_suffix }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  alarm_name          = "${var.name}-${var.environment}-target-5xx"
  alarm_description   = "Application targets returned at least the configured 5XX count for two periods."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.alb_5xx_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { LoadBalancer = var.load_balancer_arn_suffix }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_targets" {
  alarm_name          = "${var.name}-${var.environment}-unhealthy-targets"
  alarm_description   = "One or more load balancer targets are unhealthy."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { LoadBalancer = var.load_balancer_arn_suffix, TargetGroup = var.target_group_arn_suffix }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "asg_cpu" {
  alarm_name          = "${var.name}-${var.environment}-asg-cpu"
  alarm_description   = "Average ASG CPU remains above the configured threshold."
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.cpu_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { AutoScalingGroupName = var.autoscaling_group_name }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name          = "${var.name}-${var.environment}-rds-cpu"
  alarm_description   = "RDS CPU remains above the configured threshold."
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.cpu_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { DBInstanceIdentifier = var.database_identifier }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_metric_alarm" "rds_connections" {
  alarm_name          = "${var.name}-${var.environment}-rds-connections"
  alarm_description   = "RDS connection count is approaching the small demo instance limit."
  namespace           = "AWS/RDS"
  metric_name         = "DatabaseConnections"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { DBInstanceIdentifier = var.database_identifier }
  alarm_actions       = [aws_sns_topic.alarms.arn]
  tags                = { Project = var.name, Environment = var.environment }
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = "${var.name}-${var.environment}"
  dashboard_body = jsonencode({
    widgets = [
      { type = "metric", x = 0, y = 0, width = 12, height = 6, properties = { title = "ALB requests and 5XX", region = var.region, metrics = [["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.load_balancer_arn_suffix, { stat = "Sum" }], [".", "HTTPCode_ELB_5XX_Count", ".", ".", { stat = "Sum", yAxis = "right" }]], period = 300 } },
      { type = "metric", x = 12, y = 0, width = 12, height = 6, properties = { title = "Unhealthy targets", region = var.region, metrics = [["AWS/ApplicationELB", "UnHealthyHostCount", "LoadBalancer", var.load_balancer_arn_suffix, "TargetGroup", var.target_group_arn_suffix]], period = 60 } },
      { type = "metric", x = 0, y = 6, width = 12, height = 6, properties = { title = "Application CPU", region = var.region, metrics = [["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.autoscaling_group_name]], period = 300 } },
      { type = "metric", x = 12, y = 6, width = 12, height = 6, properties = { title = "RDS CPU and connections", region = var.region, metrics = [["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.database_identifier], [".", "DatabaseConnections", ".", ".", { yAxis = "right" }]], period = 300 } }
    ]
  })
}

