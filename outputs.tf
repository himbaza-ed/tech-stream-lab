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
