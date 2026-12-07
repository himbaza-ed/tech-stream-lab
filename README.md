# TechStream: the "Self-Healing" system

TechStream wants to cut Mean Time To Resolution: monitor an application, detect anomalies, and
fix them automatically before an engineer is woken.

Lab brief: [DevOps-Labs / TechStream](https://github.com/AmaliTech-Training-Academy/DevOps-Labs/blob/main/AI%20for%20devops/TechStream.md)

![Architecture](docs/diagrams/architecture.png)

## Status against the brief

| Brief requirement | Where |
|---|---|
| Deploy an app to monitor (a buggy web server) | `app/app.py` on an ASG behind an ALB: `terraform/modules/webapp` |
| Dashboard latency, traffic, errors, saturation | CloudWatch dashboard: `terraform/modules/monitoring` |
| Chaos script (spike CPU or force HTTP 500s) | `scripts/chaos.py` |
| CloudWatch alarm on error rate > 5% | `terraform/modules/monitoring` |
| EventBridge rule on the alarm | `terraform/modules/monitoring` |
| Lambda that restarts the service and scales the ASG out | `terraform/modules/monitoring` (`files/remediate.py`) |
| DevOps Guru enabled on the stack | `terraform/modules/devopsguru` |
| Run chaos again, export the DevOps Guru insight | `docs/chaos-drill-runbook.md`, `scripts/export_devops_guru_insights.py` |

**Not yet done:** nothing has been applied to AWS, so there is no real run to show: no dashboard
screenshots, remediation log or exported insight yet (`docs/devops-guru-insight.json` does not
exist). `terraform fmt` and `terraform validate` pass, the web server and chaos script were run
locally, and the remediation Lambda and export script were tested against stubbed AWS clients.
The first apply is the real test of the instance bootstrap, the agent config and the alarm.

## Repository layout

```
.
├── README.md
├── app/
│   └── app.py                    # the deliberately buggy web server (Python stdlib only)
├── terraform/                    # all infrastructure
│   ├── main.tf
│   ├── providers.tf
│   ├── variables.tf
│   ├── outputs.tf
│   ├── versions.tf
│   ├── terraform.tfvars.example
│   └── modules/
│       ├── vpc/                  # VPC, 2 public subnets, internet gateway
│       ├── webapp/               # ALB + ASG + CloudWatch agent + log group
│       ├── monitoring/           # dashboard, alarm, EventBridge rule, remediation Lambda
│       └── devopsguru/           # DevOps Guru resource collection (by tag)
├── scripts/
│   ├── chaos.py                  # inject HTTP 500s / CPU / latency, generate traffic
│   └── export_devops_guru_insights.py
└── docs/
    ├── chaos-drill-runbook.md    # the end-to-end drill
    └── diagrams/
        ├── architecture.py       # regenerates architecture.png
        └── architecture.png
```

Each module has its own README with inputs, outputs and design decisions:
[`vpc`](terraform/modules/vpc/README.md), [`webapp`](terraform/modules/webapp/README.md),
[`monitoring`](terraform/modules/monitoring/README.md), [`devopsguru`](terraform/modules/devopsguru/README.md).

## What is deployed

- **Network:** one VPC, two public subnets in two availability zones, an internet gateway.
  There is no NAT gateway (it bills hourly), so the instances sit in public subnets and their
  security group only allows the app port from the load balancer.
- **Application:** an Auto Scaling Group (2 to 4 `t3.micro`, Amazon Linux 2023, IMDSv2 required,
  encrypted disks) behind an internet-facing ALB. An ASG is used because the brief's
  remediation can scale it out.
- **Observability:** the CloudWatch agent publishes memory and disk metrics, aggregated by ASG
  name, and ships the app's JSON request log to a log group. A dashboard shows the four Golden
  Signals.
- **Self-healing:** an alarm on error rate > 5% (2 consecutive minutes, ignoring minutes with
  fewer than 10 requests) feeds an EventBridge rule, which runs a Lambda. The Lambda restarts
  `techstream-app` on the in-service instances through SSM Run Command (half at a time) and
  raises the ASG's desired capacity by one, never above its maximum. Its IAM role can only touch
  that one ASG and instances tagged with this project.
- **AI analysis:** DevOps Guru analyses every resource carrying the `DevOps-Guru-<project>` tag,
  which the root passes to every module.

### The buggy web server

`app/app.py` serves `/`, `/work` and `/health`. Fault injection needs the `X-Chaos-Token` header:

| Call | Effect |
|---|---|
| `POST /chaos/errors?rate=0.9&duration=600` | Fail that fraction of requests with HTTP 500 |
| `POST /chaos/latency?ms=1500&duration=300` | Delay every request |
| `POST /chaos/cpu?seconds=120&workers=2` | Burn CPU |
| `POST /chaos/reset`, `GET /chaos/status` | Clear faults, inspect faults |

Faults are per instance and in memory, so restarting the `techstream-app` service clears them.
`/health` is exempt, so chaos appears as 5xx errors for the alarm instead of the ALB replacing
instances. Details in the [webapp README](terraform/modules/webapp/README.md).

## Deploying

Requires Terraform >= 1.5 and AWS credentials for the target account. The scripts need Python 3
(`chaos.py` uses only the standard library; the insight export needs `boto3`).

```sh
cd terraform
cp terraform.tfvars.example terraform.tfvars   # then edit it
terraform init
terraform plan
terraform apply
```

In `terraform.tfvars`, replace every `CHANGE-ME`:

- `cost_center`: applied as the `CostCenter` tag.
- `allowed_ingress_cidrs`: your own IP as a `/32`. There is no default, on purpose.
- `chaos_token`: generate with `openssl rand -hex 24`. It ends up in instance user data and in
  Terraform state, so use a throwaway value.

Outputs: `alb_dns_name` (the app is at `http://<alb_dns_name>/`), `asg_name`, `log_group_name`,
`dashboard_url`, `alarm_name`, `remediation_function_name`.

Then run the drill in [`docs/chaos-drill-runbook.md`](docs/chaos-drill-runbook.md). In short:

```sh
# from the repo root
export ALB_DNS_NAME=$(terraform -chdir=terraform output -raw alb_dns_name)
export CHAOS_TOKEN=<your chaos_token>
python scripts/chaos.py errors --rate 0.9 --duration 600   # watch the alarm fire and the stack heal
```

Tear down with `terraform destroy` (from `terraform/`).

## Notes

- **Shared account:** every resource carries `Project` and `CostCenter` tags. The provider's
  `default_tags` do not reach instances launched by the ASG, so the root module passes the same
  tags down explicitly.
- **HTTP only:** the lab has no domain or certificate, so the ALB listens on port 80.
- **Cost:** two to four `t3.micro` instances with detailed monitoring, one ALB, and DevOps Guru
  (billed per analysed resource-hour). Destroy the stack when you are not using it.
- **After a drill** the ASG stays scaled out; nothing scales it back in. The runbook shows how to reset it.
- **Regenerating the diagram:** `pip install diagrams`, install Graphviz, then
  `python docs/diagrams/architecture.py`.
