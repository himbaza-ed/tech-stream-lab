data "aws_availability_zones" "available" {
  state = "available"

  # Skip Local Zones and Wavelength Zones, which need opting in.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  availability_zones = var.availability_zones != null ? var.availability_zones : slice(data.aws_availability_zones.available.names, 0, 2)

  # AZ name -> index, which also picks each subnet's CIDR block.
  subnet_index = { for i, az in local.availability_zones : az => i }
}

################################################################################
# VPC
################################################################################

resource "aws_vpc" "this" {
  cidr_block = var.cidr_block

  # Instances need DNS to resolve the CloudWatch and SSM endpoints.
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, {
    Name = var.name
  })

  lifecycle {
    precondition {
      condition     = tonumber(split("/", var.cidr_block)[1]) + var.subnet_newbits <= 28
      error_message = "cidr_block prefix plus subnet_newbits must be at most 28: AWS subnets can be no smaller than /28."
    }
  }
}

# Take over the VPC's default security group and leave it with no rules, so
# anything launched without an explicit security group gets no access at all.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, {
    Name = "${var.name}-default-deny"
  })
}

################################################################################
# Internet gateway and public subnets
#
# The ALB must be reachable from the internet and the instances must reach the
# CloudWatch and SSM APIs, so unlike finCorp-lab this VPC has an internet
# gateway. There is deliberately no NAT gateway: see README.md.
################################################################################

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, {
    Name = var.name
  })
}

resource "aws_subnet" "public" {
  for_each = local.subnet_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr_block, var.subnet_newbits, each.value)

  # Instances in these subnets get a public IP so they can use the internet
  # gateway. Inbound access is still controlled by security groups.
  map_public_ip_on_launch = true

  tags = merge(var.tags, {
    Name = "${var.name}-public-${each.key}"
    Tier = "public"
  })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, {
    Name = "${var.name}-public"
  })
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}
