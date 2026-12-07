################################################################################
# Network
################################################################################

module "vpc" {
  source = "./modules/vpc"

  name       = var.project_name
  cidr_block = var.vpc_cidr_block

  tags = {
    Project    = var.project_name
    CostCenter = var.cost_center
  }
}

################################################################################
# The application to monitor
################################################################################

module "webapp" {
  source = "./modules/webapp"

  name              = var.project_name
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids

  app_source            = file("${path.module}/../app/app.py")
  allowed_ingress_cidrs = var.allowed_ingress_cidrs
  chaos_token           = var.chaos_token

  instance_type    = var.instance_type
  min_size         = var.asg_min_size
  desired_capacity = var.asg_desired_capacity
  max_size         = var.asg_max_size

  # default_tags do not reach instances launched by the ASG, so pass them in.
  tags = {
    Project    = var.project_name
    CostCenter = var.cost_center
  }
}
