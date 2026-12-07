variable "name" {
  description = "Name prefix for the dashboard, alarm, rule, function and role."
  type        = string
}

variable "alb_arn_suffix" {
  description = "ARN suffix of the load balancer (the LoadBalancer metric dimension)."
  type        = string
}

variable "target_group_arn_suffix" {
  description = "ARN suffix of the target group (the TargetGroup metric dimension)."
  type        = string
}

variable "asg_name" {
  description = "Name of the Auto Scaling Group to watch and remediate."
  type        = string
}

variable "service_name" {
  description = "systemd unit the remediation restarts on each instance."
  type        = string
}

variable "log_group_name" {
  description = "Application log group, shown on the dashboard."
  type        = string
}

variable "error_rate_threshold" {
  description = "Alarm when the percentage of requests answered with a 5xx by the targets exceeds this."
  type        = number
  default     = 5

  validation {
    condition     = var.error_rate_threshold > 0 && var.error_rate_threshold < 100
    error_message = "error_rate_threshold must be between 0 and 100 (percent)."
  }
}

variable "min_request_count" {
  description = "Minimum requests in a minute before the error rate counts. Below this the rate is treated as 0, so one failed request in a quiet minute cannot trip the alarm."
  type        = number
  default     = 10

  validation {
    condition     = var.min_request_count >= 1
    error_message = "min_request_count must be at least 1."
  }
}

variable "remediation_actions" {
  description = "What the remediation Lambda does when the alarm fires: \"restart\" (restart the service on every in-service instance through SSM Run Command, half at a time) and/or \"scale_out\" (raise the ASG's desired capacity, never above its maximum)."
  type        = list(string)
  default     = ["restart", "scale_out"]

  validation {
    condition     = length(var.remediation_actions) > 0 && alltrue([for a in var.remediation_actions : contains(["restart", "scale_out"], a)])
    error_message = "remediation_actions must be a non-empty list containing only \"restart\" and \"scale_out\"."
  }
}

variable "scale_out_step" {
  description = "Instances added to the ASG per remediation."
  type        = number
  default     = 1

  validation {
    condition     = var.scale_out_step >= 1
    error_message = "scale_out_step must be at least 1."
  }
}

variable "log_retention_days" {
  description = "Retention of the remediation Lambda's log group, in days."
  type        = number
  default     = 7
}

variable "tags" {
  description = "Tags for every taggable resource. Must include Project: the remediation role may only run commands on instances carrying the same Project tag."
  type        = map(string)

  validation {
    condition     = contains(keys(var.tags), "Project")
    error_message = "tags must include a Project key; the remediation IAM policy is scoped by it."
  }
}
