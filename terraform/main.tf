locals {
  # Passed to every module. The provider's default_tags do not reach instances
  # launched by the ASG, and DevOps Guru and the remediation role both select
  # resources by tag, so the tags are handed down explicitly.
  tags = merge(
    {
      Project    = var.project_name
      CostCenter = var.cost_center
    },
    module.devopsguru.boundary_tag,
  )
}

################################################################################
# Network
################################################################################

module "vpc" {
  source = "./modules/vpc"

  name       = var.project_name
  cidr_block = var.vpc_cidr_block

  tags = local.tags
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

  tags = local.tags
}

################################################################################
# Dashboard, alarm, EventBridge rule and remediation
################################################################################

module "monitoring" {
  source = "./modules/monitoring"

  name                    = var.project_name
  alb_arn_suffix          = module.webapp.alb_arn_suffix
  target_group_arn_suffix = module.webapp.target_group_arn_suffix
  asg_name                = module.webapp.asg_name
  service_name            = module.webapp.service_name
  log_group_name          = module.webapp.log_group_name

  tags = local.tags
}

################################################################################
# DevOps Guru
################################################################################

module "devopsguru" {
  source = "./modules/devopsguru"

  name = var.project_name
}
