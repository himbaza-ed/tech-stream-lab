# vpc

The network for TechStream's monitored web app: one VPC, two public subnets in two
availability zones, an internet gateway and one public route table.

Same shape as finCorp-lab's `vpc` module, with the opposite networking decision.

## Public subnets and an internet gateway (a decision, not an omission)

finCorp-lab's VPC has no internet gateway because a database needs no egress. This one does:

- **The web server has to be reachable.** The Application Load Balancer is internet-facing and
  needs public subnets in two availability zones.
- **The web server has to reach CloudWatch.** The CloudWatch agent pushes metrics and logs,
  and SSM Run Command (a candidate remediation) needs the SSM endpoints. Both are public AWS
  APIs reached over the internet gateway.

There is **no NAT gateway and no private subnets**. A NAT gateway bills per hour whether or not
it carries traffic, and this is a shared sandbox. Instances therefore live in the public
subnets with a public IP, and the **security groups** are what keep them closed: the
`webapp` module only allows the app port from the load balancer's security group, and the VPC's
default security group is stripped of all rules.

If the lab later needs private instances, add private subnets plus VPC endpoints for
`logs`, `monitoring` and `ssm*` before reaching for a NAT gateway.

## What it creates

| Resource | Notes |
|---|---|
| `aws_vpc` | DNS support and DNS hostnames on |
| `aws_default_security_group` | Takes over the default security group and leaves it with **no rules** |
| `aws_internet_gateway` | Attached to the VPC |
| `aws_subnet` × 2 | Public (`map_public_ip_on_launch = true`), one per availability zone |
| `aws_route_table` + `aws_route` + 2 associations | Local route plus `0.0.0.0/0` via the internet gateway |

Subnet CIDRs are carved from `cidr_block` with `cidrsubnet(cidr_block, subnet_newbits, index)`.
A `/16` VPC with the default `subnet_newbits = 8` gives `x.y.0.0/24` and `x.y.1.0/24`.

## Usage

```hcl
module "vpc" {
  source = "./modules/vpc"

  name       = "tech-stream-lab"
  cidr_block = "10.50.0.0/16"
  tags       = { Project = "tech-stream-lab", CostCenter = "..." }
}
```

## Inputs

| Name | Description | Type | Default | Required |
|---|---|---|---|:---:|
| `name` | VPC name; prefixes the Name tags of its subnets, route table and internet gateway | `string` | n/a | yes |
| `cidr_block` | VPC CIDR, prefix `/16` to `/24` | `string` | n/a | yes |
| `subnet_newbits` | Bits added to the VPC prefix per subnet | `number` | `8` | no |
| `availability_zones` | Exactly two AZ names; null picks the first two available | `list(string)` | `null` | no |
| `tags` | Tags for every taggable resource, on top of provider `default_tags` | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
|---|---|
| `vpc_id` | VPC ID |
| `vpc_cidr_block` | VPC CIDR |
| `public_subnet_ids` | The two public subnet IDs, ordered like `availability_zones` |
| `availability_zones` | The two AZs used |
| `public_route_table_id` | Public route table ID |
| `internet_gateway_id` | Internet gateway ID |

## Notes

- With `availability_zones = null`, the zones come from the `aws_availability_zones` data
  source, which reads the region at plan time. Pin them if you need the same zones every run.
- An ALB needs subnets in at least two availability zones; this module always creates exactly two.
