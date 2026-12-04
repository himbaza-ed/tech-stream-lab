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
