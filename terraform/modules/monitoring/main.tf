data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  region = data.aws_region.current.name

  alb_dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }
  asg_dimensions = {
    AutoScalingGroupName = var.asg_name
  }

  alarm_name    = "${var.name}-error-rate"
  function_name = "${var.name}-remediate"

  # Error rate as a percentage of requests. RequestCount and the 5xx count are
  # both missing in a minute with no traffic or no errors, so FILL turns a
  # missing error count into 0, and IF ignores minutes too quiet to judge.
  error_rate_expression = "IF(req >= ${var.min_request_count}, 100 * FILL(err, 0) / req, 0)"
}

################################################################################
# Alarm: error rate > threshold
################################################################################

resource "aws_cloudwatch_metric_alarm" "error_rate" {
  alarm_name          = local.alarm_name
  alarm_description   = "More than ${var.error_rate_threshold}% of requests to ${var.name} were answered with a 5xx. EventBridge routes this alarm to the remediation Lambda."
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.error_rate_threshold
  evaluation_periods  = 2
  datapoints_to_alarm = 2

  # No traffic is not an outage.
  treat_missing_data = "notBreaching"

  metric_query {
    id          = "rate"
    expression  = local.error_rate_expression
    label       = "Error rate (%)"
    return_data = true
  }

  metric_query {
    id = "req"

    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      period      = 60
      stat        = "Sum"
      dimensions  = local.alb_dimensions
    }
  }

  metric_query {
    id = "err"

    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      period      = 60
      stat        = "Sum"
      dimensions  = local.alb_dimensions
    }
  }

  tags = var.tags
}

################################################################################
# Remediation Lambda
################################################################################

data "archive_file" "remediate" {
  type        = "zip"
  source_file = "${path.module}/files/remediate.py"
  output_path = "${path.module}/remediate.zip"
}

resource "aws_cloudwatch_log_group" "remediate" {
  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = var.log_retention_days

  tags = var.tags
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "remediate" {
  name               = local.function_name
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json

  tags = var.tags
}

data "aws_iam_policy_document" "remediate" {
  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.remediate.arn}:*"]
  }

  # Read-only, and this API does not support resource-level scoping.
  statement {
    sid       = "DescribeGroups"
    actions   = ["autoscaling:DescribeAutoScalingGroups"]
    resources = ["*"]
  }

  statement {
    sid       = "ScaleOnlyThisGroup"
    actions   = ["autoscaling:SetDesiredCapacity"]
    resources = ["arn:aws:autoscaling:${local.region}:${data.aws_caller_identity.current.account_id}:autoScalingGroup:*:autoScalingGroupName/${var.asg_name}"]
  }

  statement {
    sid       = "RunShellScriptDocumentOnly"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ssm:${local.region}::document/AWS-RunShellScript"]
  }

  # Commands can only reach instances tagged for this project, so another
  # team's instances in the shared account are out of reach.
  statement {
    sid       = "CommandsOnlyOnProjectInstances"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ec2:${local.region}:${data.aws_caller_identity.current.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Project"
      values   = [var.tags["Project"]]
    }
  }
}

resource "aws_iam_role_policy" "remediate" {
  name   = "remediate"
  role   = aws_iam_role.remediate.id
  policy = data.aws_iam_policy_document.remediate.json
}

resource "aws_lambda_function" "remediate" {
  function_name    = local.function_name
  role             = aws_iam_role.remediate.arn
  runtime          = "python3.12"
  handler          = "remediate.handler"
  filename         = data.archive_file.remediate.output_path
  source_code_hash = data.archive_file.remediate.output_base64sha256
  timeout          = 30
  memory_size      = 128

  environment {
    variables = {
      ASG_NAME     = var.asg_name
      SERVICE_NAME = var.service_name
      ACTIONS      = join(",", var.remediation_actions)
      SCALE_STEP   = tostring(var.scale_out_step)
    }
  }

  depends_on = [aws_cloudwatch_log_group.remediate, aws_iam_role_policy.remediate]

  tags = var.tags
}

################################################################################
# EventBridge: alarm -> Lambda
################################################################################

resource "aws_cloudwatch_event_rule" "alarm" {
  name        = "${var.name}-error-rate-alarm"
  description = "Runs the remediation Lambda when ${local.alarm_name} goes to ALARM."

  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = [local.alarm_name]
      state     = { value = ["ALARM"] }
    }
  })

  tags = var.tags
}

resource "aws_cloudwatch_event_target" "remediate" {
  rule = aws_cloudwatch_event_rule.alarm.name
  arn  = aws_lambda_function.remediate.arn
}

resource "aws_lambda_permission" "eventbridge" {
  statement_id  = "AllowEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.remediate.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.alarm.arn
}

################################################################################
# Golden Signals dashboard
################################################################################

resource "aws_cloudwatch_dashboard" "golden_signals" {
  dashboard_name = "${var.name}-golden-signals"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = {
          markdown = "# ${var.name}: Golden Signals\n**Latency** and **Traffic** from the ALB, **Errors** from the ALB (alarm threshold ${var.error_rate_threshold}%), **Saturation** from EC2 and the CloudWatch agent. Remediation: ${join(" + ", var.remediation_actions)}."
        }
      },
      {
        type = "metric", x = 0, y = 2, width = 12, height = 6
        properties = {
          title  = "Latency: target response time"
          region = local.region
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { stat = "p50", label = "p50" }],
            ["...", { stat = "p99", label = "p99" }],
          ]
          yAxis = { left = { label = "seconds", min = 0 } }
        }
      },
      {
        type = "metric", x = 12, y = 2, width = 12, height = 6
        properties = {
          title  = "Traffic: requests per minute"
          region = local.region
          view   = "timeSeries"
          stat   = "Sum"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { label = "requests" }],
          ]
          yAxis = { left = { min = 0 } }
        }
      },
      {
        type = "metric", x = 0, y = 8, width = 12, height = 6
        properties = {
          title  = "Errors: error rate (%) vs alarm threshold"
          region = local.region
          view   = "timeSeries"
          period = 60
          metrics = [
            [{ expression = local.error_rate_expression, label = "Error rate (%)", id = "rate" }],
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { id = "req", stat = "Sum", visible = false }],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { id = "err", stat = "Sum", visible = false }],
          ]
          yAxis       = { left = { label = "%", min = 0, max = 100 } }
          annotations = { horizontal = [{ label = "alarm threshold", value = var.error_rate_threshold, color = "#d62728" }] }
        }
      },
      {
        type = "metric", x = 12, y = 8, width = 12, height = 6
        properties = {
          title  = "Errors: 5xx responses per minute"
          region = local.region
          view   = "timeSeries"
          stat   = "Sum"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { label = "from the app (target)" }],
            ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "from the load balancer" }],
          ]
          yAxis = { left = { min = 0 } }
        }
      },
      {
        type = "metric", x = 0, y = 14, width = 8, height = 6
        properties = {
          title  = "Saturation: CPU (%)"
          region = local.region
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          metrics = [
            ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.asg_name, { label = "average across the group" }],
            ["...", { stat = "Maximum", label = "busiest instance" }],
          ]
          yAxis = { left = { min = 0, max = 100 } }
        }
      },
      {
        type = "metric", x = 8, y = 14, width = 8, height = 6
        properties = {
          title  = "Saturation: memory and disk used (%)"
          region = local.region
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          metrics = [
            ["CWAgent", "mem_used_percent", "AutoScalingGroupName", var.asg_name, { label = "memory" }],
            ["CWAgent", "disk_used_percent", "AutoScalingGroupName", var.asg_name, { label = "disk /" }],
          ]
          yAxis = { left = { min = 0, max = 100 } }
        }
      },
      {
        type = "metric", x = 16, y = 14, width = 8, height = 6
        properties = {
          title  = "Scale: instances in the group"
          region = local.region
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          metrics = [
            ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", var.asg_name, { label = "in service" }],
            ["AWS/AutoScaling", "GroupDesiredCapacity", "AutoScalingGroupName", var.asg_name, { label = "desired" }],
            ["AWS/AutoScaling", "GroupMaxSize", "AutoScalingGroupName", var.asg_name, { label = "max" }],
          ]
          yAxis = { left = { min = 0 } }
        }
      },
      {
        type = "alarm", x = 0, y = 20, width = 6, height = 4
        properties = {
          title  = "Error-rate alarm"
          alarms = [aws_cloudwatch_metric_alarm.error_rate.arn]
        }
      },
      {
        type = "log", x = 6, y = 20, width = 18, height = 6
        properties = {
          title  = "Recent 5xx requests (application log)"
          region = local.region
          view   = "table"
          query  = "SOURCE '${var.log_group_name}' | fields @timestamp, host, method, path, status, ms | filter status >= 500 | sort @timestamp desc | limit 20"
        }
      },
    ]
  })
}
