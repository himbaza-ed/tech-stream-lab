# TechStream: the "Self-Healing" system

TechStream wants to cut Mean Time To Resolution: monitor an application, detect anomalies, and
fix them automatically before an engineer is woken.

Lab brief: [DevOps-Labs / TechStream](https://github.com/AmaliTech-Training-Academy/DevOps-Labs/blob/main/AI%20for%20devops/TechStream.md)

![Architecture](docs/diagrams/architecture.png)

Solid parts are built. Dashed grey parts ("Not built yet") are still to do.

## Status against the brief

| Brief requirement | Status |
|---|---|
| Deploy an app to monitor (a buggy web server) | **Built.** ASG of web servers behind an ALB, with on-demand fault injection |
| Metrics for the Golden Signals sources | **Built.** ALB, EC2 and CloudWatch agent (memory, disk) metrics, plus an app log group |
| Dashboard latency, traffic, errors, saturation | Not built |
| Chaos script (spike CPU or force HTTP 500s) | Not built. The app's `/chaos/*` endpoints it will call **are** built |
| CloudWatch alarm on error rate > 5% | Not built |
| EventBridge rule on the alarm | Not built |
| Lambda or SSM Run Command that restarts the service or scales the ASG out | Not built. The ASG and the `techstream-app` service it targets exist |
| Amazon DevOps Guru enabled, insight exported after a second chaos run | Not built |

Nothing has been applied to AWS yet. `terraform fmt` and `terraform validate` pass, and the web
server has been run and exercised locally.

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
│       └── webapp/               # ALB + ASG + CloudWatch agent + log group
│           └── files/            # instance bootstrap script and agent config templates
└── docs/
    └── diagrams/
        ├── architecture.py       # regenerates architecture.png
        └── architecture.png
```

Each module has its own README with inputs, outputs and design decisions:
[`vpc`](terraform/modules/vpc/README.md), [`webapp`](terraform/modules/webapp/README.md).

## What is deployed

- **Network:** one VPC, two public subnets in two availability zones, an internet gateway.
  There is no NAT gateway (it bills hourly), so the instances sit in public subnets and their
  security group only allows the app port from the load balancer.
- **Application:** an Auto Scaling Group (2 to 4 `t3.micro`, Amazon Linux 2023, IMDSv2 required,
  encrypted disks) behind an internet-facing ALB. An ASG is used because the brief's
  remediation can scale it out.
- **Observability:** the CloudWatch agent publishes memory and disk metrics, aggregated by ASG
  name, and ships the app's JSON request log to a log group.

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

Requires Terraform >= 1.5 and AWS credentials for the target account.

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

Outputs: `alb_dns_name` (the app is at `http://<alb_dns_name>/`), `asg_name`, `log_group_name`.

Try the fault injection once the ALB health check is green:

```sh
ALB=$(terraform output -raw alb_dns_name)
curl -X POST -H "X-Chaos-Token: $TOKEN" "http://$ALB/chaos/errors?rate=0.9&duration=600"
curl "http://$ALB/work"      # some responses are now 500
```

Tear down with `terraform destroy`.

## Notes

- **Shared account:** every resource carries `Project` and `CostCenter` tags. The provider's
  `default_tags` do not reach instances launched by the ASG, so the root module passes the same
  tags down explicitly.
- **HTTP only:** the lab has no domain or certificate, so the ALB listens on port 80.
- **Cost:** two `t3.micro` instances with detailed monitoring and one ALB. Destroy the stack when
  you are not using it.
- **Regenerating the diagram:** `pip install diagrams`, install Graphviz, then
  `python docs/diagrams/architecture.py`.
