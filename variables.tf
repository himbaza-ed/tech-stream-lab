variable "project_name" {
  description = "Project name, applied to every resource via the Project default tag."
  type        = string
  default     = "tech-stream-lab"
}

variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
}

variable "cost_center" {
  description = "Cost center, applied to every resource via the CostCenter default tag."
  type        = string
}

variable "vpc_cidr_block" {
  description = "IPv4 CIDR block of the VPC."
  type        = string
  default     = "10.50.0.0/16"
}

variable "allowed_ingress_cidrs" {
  description = "CIDR blocks allowed to reach the load balancer on port 80. No default: set this to your own IP as x.x.x.x/32."
  type        = list(string)
}

variable "chaos_token" {
  description = "Shared secret for the web app's fault-injection endpoints (X-Chaos-Token header). 16+ characters; generate with: openssl rand -hex 24"
  type        = string
  sensitive   = true
}

variable "instance_type" {
  description = "EC2 instance type for the web servers."
  type        = string
  default     = "t3.micro"
}

variable "asg_min_size" {
  description = "Minimum number of web servers."
  type        = number
  default     = 2
}

variable "asg_desired_capacity" {
  description = "Initial number of web servers. Terraform ignores later changes, because the remediation step changes it."
  type        = number
  default     = 2
}

variable "asg_max_size" {
  description = "Maximum number of web servers: the ceiling for the scale-out remediation."
  type        = number
  default     = 4
}
