output "alb_dns_name" {
  description = "DNS name of the load balancer. The app is served at http://<this>/ ."
  value       = aws_lb.this.dns_name
}

output "asg_name" {
  description = "Name of the Auto Scaling Group, for the remediation step that scales it out."
  value       = aws_autoscaling_group.this.name
}

output "log_group_name" {
  description = "Name of the CloudWatch log group holding the application's JSON request log."
  value       = aws_cloudwatch_log_group.app.name
}

output "alb_arn_suffix" {
  description = "ARN suffix of the load balancer: the LoadBalancer dimension of AWS/ApplicationELB metrics (latency, traffic, errors)."
  value       = aws_lb.this.arn_suffix
}

output "target_group_arn_suffix" {
  description = "ARN suffix of the target group: the TargetGroup dimension of AWS/ApplicationELB metrics."
  value       = aws_lb_target_group.this.arn_suffix
}

output "service_name" {
  description = "systemd unit name of the web server on each instance, for an SSM Run Command that restarts it."
  value       = "techstream-app"
}
