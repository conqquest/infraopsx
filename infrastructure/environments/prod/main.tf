module "platform" {
  source                   = "../../modules/platform"
  name                     = "infraopsx"
  environment              = var.environment
  region                   = var.region
  ami_id                   = var.ami_id
  aws_account_id           = var.aws_account_id
  app_image_uri            = var.app_image_uri
  vpc_cidr                 = "10.30.0.0/16"
  availability_zones       = ["ap-south-1a", "ap-south-1b"]
  public_subnet_cidrs      = ["10.30.0.0/24", "10.30.1.0/24"]
  app_subnet_cidrs         = ["10.30.10.0/24", "10.30.11.0/24"]
  database_subnet_cidrs    = ["10.30.20.0/24", "10.30.21.0/24"]
  nat_gateway_count        = 2
  alb_ingress_cidrs        = var.alb_ingress_cidrs
  app_instance_type        = "t3.small"
  app_min_size             = 2
  app_desired_capacity     = 2
  app_max_size             = 4
  db_instance_class        = "db.t4g.small"
  db_multi_az              = true
  db_backup_retention_days = 14
  db_deletion_protection   = true
  log_retention_days       = 30
  alarm_email              = var.alarm_email
  alb_certificate_arn      = var.alb_certificate_arn
  app_domain               = var.app_domain
}
