################################################################################
# Application
################################################################################

output "alb_dns_name" {
  description = "DNS name of the load balancer. The app is served at http://<this>/ ."
  value       = module.webapp.alb_dns_name
}

output "asg_name" {
  description = "Name of the Auto Scaling Group the remediation step scales out."
  value       = module.webapp.asg_name
}

output "log_group_name" {
  description = "CloudWatch log group holding the application's JSON request log."
  value       = module.webapp.log_group_name
}

################################################################################
# Monitoring and remediation
################################################################################

output "dashboard_url" {
  description = "Console URL of the Golden Signals dashboard."
  value       = module.monitoring.dashboard_url
}

output "alarm_name" {
  description = "Name of the error-rate alarm."
  value       = module.monitoring.alarm_name
}

output "remediation_function_name" {
  description = "Name of the remediation Lambda function."
  value       = module.monitoring.remediation_function_name
}
