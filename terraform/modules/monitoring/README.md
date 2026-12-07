# monitoring

Everything that watches the web app and heals it: the Golden Signals dashboard, the error-rate
alarm, the EventBridge rule on that alarm, and the Lambda that remediates.

```
ALB metrics --> CloudWatch alarm (error rate > 5%) --> EventBridge rule --> Lambda
                                                                              |-- SSM Run Command: restart techstream-app
                                                                              '-- ASG: desired capacity + 1 (capped at max)
```

## What it creates

| Resource | Notes |
|---|---|
| `aws_cloudwatch_dashboard` | Latency (p50/p99), traffic, errors (rate vs threshold, 5xx counts), saturation (CPU, memory, disk), instance count, alarm state, recent 5xx log lines |
| `aws_cloudwatch_metric_alarm` | Metric math: `IF(req >= 10, 100 * FILL(err, 0) / req, 0)` over 1-minute periods, alarms after 2 consecutive breaches of `error_rate_threshold` (5%) |
| `aws_cloudwatch_event_rule` + target | Matches `CloudWatch Alarm State Change` for this alarm, state `ALARM` only |
| `aws_lambda_function` (Python 3.12) | `files/remediate.py`; plus its log group, role and `aws_lambda_permission` for EventBridge |

## Design decisions

- **Error rate needs traffic.** The expression ignores minutes with fewer than `min_request_count`
  (10) requests, so one failure in a quiet minute cannot page anyone, and `treat_missing_data` is
  `notBreaching`: no traffic is not an outage. The flip side is that the alarm cannot fire
  unless something is sending requests, which is why `scripts/chaos.py errors` sends traffic.
- **Both remediations by default** (`remediation_actions = ["restart", "scale_out"]`), because the
  brief allows either. Restart clears the injected faults; scale-out adds capacity. Pick one with
  the variable.
- **Restart goes half the fleet at a time** (`MaxConcurrency = 50%`) so it does not take every
  instance down at once.
- **Scale-out never exceeds the ASG's `max_size`**, and nothing scales back in: reset
  `desired_capacity` by hand after a drill. The webapp module ignores `desired_capacity` drift.
- **The IAM role is fenced by tag and by name** (this is a shared account):
  `SetDesiredCapacity` only on this one ASG's ARN; `SendCommand` only with the
  `AWS-RunShellScript` document and only on instances whose `Project` tag equals this project's.
  `DescribeAutoScalingGroups` is read-only and cannot be scoped, so it is `*`.
- **No notification target.** The brief is about fixing before waking an engineer. Add an SNS
  topic as a second rule target if the on-call should still be told.

## Inputs

| Name | Description | Type | Default | Required |
|---|---|---|---|:---:|
| `name` | Name prefix | `string` | n/a | yes |
| `alb_arn_suffix` | `LoadBalancer` metric dimension | `string` | n/a | yes |
| `target_group_arn_suffix` | `TargetGroup` metric dimension | `string` | n/a | yes |
| `asg_name` | ASG to watch and remediate | `string` | n/a | yes |
| `service_name` | systemd unit to restart | `string` | n/a | yes |
| `log_group_name` | App log group, for the dashboard | `string` | n/a | yes |
| `tags` | Tags; must include `Project` | `map(string)` | n/a | yes |
| `error_rate_threshold` | Alarm threshold, percent | `number` | `5` | no |
| `min_request_count` | Requests per minute below which the rate counts as 0 | `number` | `10` | no |
| `remediation_actions` | Any of `restart`, `scale_out` | `list(string)` | both | no |
| `scale_out_step` | Instances added per remediation | `number` | `1` | no |
| `log_retention_days` | Lambda log retention | `number` | `7` | no |

## Outputs

`dashboard_name`, `dashboard_url`, `alarm_name`, `event_rule_name`, `remediation_function_name`.

## Notes

- The module builds `remediate.zip` next to `main.tf` with the `archive` provider (gitignored).
- `remediate.py` was tested with stubbed AWS clients; it has not run against real AWS.
