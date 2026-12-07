output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr_block" {
  description = "IPv4 CIDR block of the VPC."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "IDs of the two public subnets, in the same order as availability_zones."
  value       = [for az in local.availability_zones : aws_subnet.public[az].id]
}

output "availability_zones" {
  description = "Availability zones of the public subnets, in the same order as public_subnet_ids."
  value       = local.availability_zones
}

output "public_route_table_id" {
  description = "ID of the public route table (local route plus the default route to the internet gateway)."
  value       = aws_route_table.public.id
}

output "internet_gateway_id" {
  description = "ID of the internet gateway."
  value       = aws_internet_gateway.this.id
}
