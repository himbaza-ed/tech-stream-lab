# webapp

The thing TechStream monitors: an Auto Scaling Group of small web servers behind an internet-facing
Application Load Balancer, with the CloudWatch agent installed so memory and disk are metrics
alongside CPU.

It is an **ASG on purpose**: the brief's remediation step is "restart the service *or scale the
ASG out*", and scaling out needs a group to scale.

## What it creates

| Resource | Notes |
|---|---|
| `aws_lb` + listener + target group | Internet-facing ALB, HTTP :80 forwarding to the instances on :8080. Health check `GET /health` |
| `aws_autoscaling_group` + `aws_launch_template` | Amazon Linux 2023, IMDSv2 required, encrypted gp3 root volume, detailed monitoring, rolling instance refresh |
| Two security groups | ALB: port 80 from `allowed_ingress_cidrs` only. Instances: port 8080 from the ALB's security group only, HTTPS out |
| `aws_iam_role` + instance profile | `CloudWatchAgentServerPolicy` (agent) and `AmazonSSMManagedInstanceCore` (Run Command) |
| `aws_cloudwatch_log_group` | `/<name>/app`, receives the app's JSON request log |

On each instance, `user_data` installs the CloudWatch agent, creates a `techstream` system user,
installs the app (`app_source`) as the `techstream-app` systemd service, and starts the agent with
`files/cloudwatch-agent.json.tftpl`. Nothing needs to be built or uploaded first.

## The buggy web server (`app/app.py` at the repo root)

Python standard library only. One JSON line per request is written to
`/var/log/techstream-app/app.log` and shipped to the log group.

| Endpoint | Behaviour |
|---|---|
| `GET /` | 200, names the instance |
| `GET /work` | 200 after a few milliseconds of simulated work: use it to generate traffic |
| `GET /health` | 200 always. **Exempt from fault injection** so chaos produces 5xx *errors* for the alarm instead of the ALB quietly replacing instances |

Fault injection needs the header `X-Chaos-Token: <chaos_token>`; without it every `/chaos/*` call gets 403.

| Endpoint | Effect |
|---|---|
| `GET /chaos/status` | Current faults on this instance |
| `POST /chaos/errors?rate=0.8&duration=300` | Fail that fraction of requests with HTTP 500 |
| `POST /chaos/latency?ms=1500&duration=300` | Delay every request |
| `POST /chaos/cpu?seconds=120&workers=2` | Burn CPU in child processes |
| `POST /chaos/reset` | Clear every fault |

Things to know when using `scripts/chaos.py` (or calling the endpoints yourself):

- **Faults are per instance and in memory.** The ALB sends each call to one instance, so a script
  that wants every instance affected must call the endpoint repeatedly. `scripts/chaos.py` does
  this until it has reached `--instances` distinct hosts.
- **A restart of `techstream-app` clears the faults.** That is what makes the restart a real
  remediation. Errors and latency also expire after `duration` seconds (default 300, max 3600).
- Example:

  ```sh
  curl -X POST -H "X-Chaos-Token: $TOKEN" "http://$ALB/chaos/errors?rate=0.9&duration=600"
  ```

## Metrics available for the Golden Signals

| Signal | Source |
|---|---|
| Latency | `AWS/ApplicationELB` `TargetResponseTime` (dimensions `LoadBalancer`, `TargetGroup`: see `alb_arn_suffix`, `target_group_arn_suffix`) |
| Traffic | `AWS/ApplicationELB` `RequestCount` |
| Errors | `HTTPCode_Target_5XX_Count` over `RequestCount` (error rate), plus the app log in the log group |
| Saturation | `AWS/EC2` `CPUUtilization`; `CWAgent` `mem_used_percent` and `disk_used_percent`, aggregated by `AutoScalingGroupName` |
| Scale | `AWS/AutoScaling` `GroupInServiceInstances`, `GroupDesiredCapacity` (group metrics enabled) |

## Usage

```hcl
module "webapp" {
  source = "./modules/webapp"

  name              = "tech-stream-lab"
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids

  app_source            = file("${path.module}/../app/app.py")
  allowed_ingress_cidrs = ["203.0.113.7/32"]
  chaos_token           = var.chaos_token

  tags = { Project = "tech-stream-lab", CostCenter = "..." }
}
```

## Inputs

| Name | Description | Type | Default | Required |
|---|---|---|---|:---:|
| `name` | Name prefix, at most 28 characters | `string` | n/a | yes |
| `vpc_id` | VPC to deploy into | `string` | n/a | yes |
| `public_subnet_ids` | Public subnets in two or more AZs | `list(string)` | n/a | yes |
| `allowed_ingress_cidrs` | Who may reach the ALB on port 80 | `list(string)` | n/a | yes |
| `app_source` | Source of the web server script; the root passes `app/app.py` | `string` | n/a | yes |
| `chaos_token` | Secret for the fault-injection endpoints (sensitive) | `string` | n/a | yes |
| `instance_type` | Instance type | `string` | `"t3.micro"` | no |
| `min_size` | ASG minimum | `number` | `2` | no |
| `desired_capacity` | Initial ASG size (later changes are ignored by Terraform) | `number` | `2` | no |
| `max_size` | ASG maximum, the ceiling for scale-out | `number` | `4` | no |
| `log_retention_days` | Log group retention | `number` | `7` | no |
| `tags` | Tags for everything, including launched instances and volumes | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
|---|---|
| `alb_dns_name` | Load balancer DNS name |
| `asg_name` | Auto Scaling Group name |
| `log_group_name` | Application log group name |
| `alb_arn_suffix` | `LoadBalancer` metric dimension |
| `target_group_arn_suffix` | `TargetGroup` metric dimension |
| `service_name` | systemd unit to restart (`techstream-app`) |

## Decisions and caveats

- **Tags are passed in, not inherited.** The provider's `default_tags` do not reach the instances
  and volumes the ASG launches, so the root passes `Project` and `CostCenter` through `tags`, and
  the module applies them to the launch template's `tag_specifications` and the ASG's tags. The
  remediation step scopes itself by those tags.
- **`desired_capacity` is ignored after creation** (`ignore_changes`), because scaling the group out
  is the remediation. There is deliberately **no target-tracking scaling policy**: it would
  fight the remediation and blur the demo. Nothing scales the group back in; reset
  `desired_capacity` by hand after a run (see `docs/chaos-drill-runbook.md`).
- **HTTP only.** The lab has no domain or certificate, so the listener is plain HTTP on :80.
  The only secret on the wire is the chaos token. Keep `allowed_ingress_cidrs` narrow (your own
  `/32`), and treat the token as throwaway.
- **The chaos token is not a strong secret.** It is in the launch template's user data (visible
  to anyone who can describe it) and in Terraform state. It stops strangers using the chaos
  endpoints; it is not meant to guard anything else.
- **Instances are in public subnets** with public IPs and no NAT gateway (see the `vpc` module's
  README). Their security group allows no inbound traffic except from the ALB.
- **The AMI floats.** It is the latest Amazon Linux 2023 at plan time, so a plan after AWS
  publishes a new image shows a launch template change and starts a rolling instance refresh.
- **Not validated against a real instance yet.** Nothing here has been applied (the app itself
  was run locally). The first apply is where the agent install, the systemd unit and the log shipping get proven; check
  `/var/log/cloud-init-output.log` on an instance if the ALB health check never goes green.
