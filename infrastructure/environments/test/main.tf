module "platform" {
  source                   = "../../modules/platform"
  name                     = "infraopsx"
  environment              = var.environment
  region                   = var.region
  ami_id                   = var.ami_id
  aws_account_id           = var.aws_account_id
  app_image_uri            = var.app_image_uri
  vpc_cidr                 = "10.20.0.0/16"
  availability_zones       = ["ap-south-1a", "ap-south-1b"]
  public_subnet_cidrs      = ["10.20.0.0/24", "10.20.1.0/24"]
  app_subnet_cidrs         = ["10.20.10.0/24", "10.20.11.0/24"]
  database_subnet_cidrs    = ["10.20.20.0/24", "10.20.21.0/24"]
  nat_gateway_count        = 1
  alb_ingress_cidrs        = var.alb_ingress_cidrs
  app_instance_type        = "t3.micro"
  app_min_size             = 1
  app_desired_capacity     = 1
  app_max_size             = 2
  db_instance_class        = "db.t4g.micro"
  db_multi_az              = false
  db_backup_retention_days = 3
  db_deletion_protection   = false
  log_retention_days       = 14
  alarm_email              = var.alarm_email
  alb_certificate_arn      = var.alb_certificate_arn
  app_domain               = var.app_domain
}
