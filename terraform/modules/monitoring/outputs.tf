output "dashboard_name" {
  description = "Name of the Golden Signals CloudWatch dashboard."
  value       = aws_cloudwatch_dashboard.golden_signals.dashboard_name
}

output "dashboard_url" {
  description = "Console URL of the Golden Signals dashboard."
  value       = "https://${local.region}.console.aws.amazon.com/cloudwatch/home?region=${local.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.golden_signals.dashboard_name}"
}

output "alarm_name" {
  description = "Name of the error-rate alarm."
  value       = aws_cloudwatch_metric_alarm.error_rate.alarm_name
}

output "event_rule_name" {
  description = "Name of the EventBridge rule that routes the alarm to the remediation Lambda."
  value       = aws_cloudwatch_event_rule.alarm.name
}

output "remediation_function_name" {
  description = "Name of the remediation Lambda function."
  value       = aws_lambda_function.remediate.function_name
}
