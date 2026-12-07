variable "name" {
  description = "Name prefix for the load balancer, target group, ASG, IAM role and log group. At most 28 characters: ALB and target group names are limited to 32."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$", var.name)) && length(var.name) <= 28
    error_message = "name must be at most 28 characters, letters, digits and hyphens only, and must not start or end with a hyphen."
  }
}

variable "vpc_id" {
  description = "ID of the VPC to deploy into."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnet IDs, in at least two availability zones. Used by both the ALB and the ASG."
  type        = list(string)

  validation {
    condition     = length(var.public_subnet_ids) >= 2
    error_message = "public_subnet_ids must list at least two subnets in different availability zones."
  }
}

variable "allowed_ingress_cidrs" {
  description = "CIDR blocks allowed to reach the load balancer on port 80. No default on purpose: choose who can reach the app, and keep it narrow (for example your own IP as x.x.x.x/32)."
  type        = list(string)

  validation {
    condition     = length(var.allowed_ingress_cidrs) > 0 && alltrue([for c in var.allowed_ingress_cidrs : can(cidrnetmask(c))])
    error_message = "allowed_ingress_cidrs must be a non-empty list of valid IPv4 CIDR blocks."
  }
}

variable "app_source" {
  description = "Source code of the web server (a Python 3 script), installed on each instance as /opt/techstream/app.py. The root passes app/app.py."
  type        = string
}

variable "chaos_token" {
  description = "Shared secret the chaos script sends in the X-Chaos-Token header to use the app's fault-injection endpoints. Letters, digits, hyphen and underscore, 16 characters or more. It is written to the instance's user data and to Terraform state, so use a throwaway value."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{16,}$", var.chaos_token))
    error_message = "chaos_token must be at least 16 characters of letters, digits, hyphen or underscore. Generate one with: openssl rand -hex 24"
  }
}

variable "instance_type" {
  description = "EC2 instance type for the web servers."
  type        = string
  default     = "t3.micro"
}

variable "min_size" {
  description = "Minimum number of instances in the ASG."
  type        = number
  default     = 2

  validation {
    condition     = var.min_size >= 1
    error_message = "min_size must be at least 1."
  }
}

variable "desired_capacity" {
  description = "Initial number of instances. Terraform ignores later changes to this, because the remediation step changes it at runtime."
  type        = number
  default     = 2

  validation {
    condition     = var.desired_capacity >= 1
    error_message = "desired_capacity must be at least 1."
  }
}

variable "max_size" {
  description = "Maximum number of instances in the ASG. This is the ceiling for the scale-out remediation."
  type        = number
  default     = 4

  validation {
    condition     = var.max_size >= 1
    error_message = "max_size must be at least 1."
  }
}

variable "log_retention_days" {
  description = "Retention of the application log group, in days. Must be a value CloudWatch Logs accepts."
  type        = number
  default     = 7

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a retention value CloudWatch Logs accepts, such as 7, 14 or 30."
  }
}

variable "tags" {
  description = "Tags applied to every taggable resource, including the instances and volumes the ASG launches. The provider's default_tags do not reach those, so the root passes Project and CostCenter here."
  type        = map(string)
  default     = {}
}
