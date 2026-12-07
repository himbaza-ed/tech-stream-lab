variable "name" {
  description = "Name of the VPC; also prefixes the Name tag of its subnets, route table and internet gateway."
  type        = string

  validation {
    condition     = length(trimspace(var.name)) > 0
    error_message = "name must not be empty."
  }
}

variable "cidr_block" {
  description = "IPv4 CIDR block of the VPC, for example 10.50.0.0/16."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.cidr_block))
    error_message = "cidr_block must be a valid IPv4 CIDR block such as 10.50.0.0/16."
  }

  validation {
    condition     = try(tonumber(split("/", var.cidr_block)[1]) >= 16 && tonumber(split("/", var.cidr_block)[1]) <= 24, false)
    error_message = "cidr_block must have a prefix length between /16 and /24."
  }
}

variable "subnet_newbits" {
  description = "Bits added to the VPC prefix for each subnet. With a /16 VPC, 8 gives /24 subnets."
  type        = number
  default     = 8

  validation {
    condition     = var.subnet_newbits >= 1 && var.subnet_newbits <= 12
    error_message = "subnet_newbits must be between 1 and 12."
  }
}

variable "availability_zones" {
  description = "Exactly two availability zone names for the public subnets. Null uses the first two available zones in the region."
  type        = list(string)
  default     = null

  validation {
    condition     = var.availability_zones == null ? true : (length(var.availability_zones) == 2 && length(distinct(var.availability_zones)) == 2)
    error_message = "availability_zones must be null or list exactly two different zones."
  }
}

variable "tags" {
  description = "Tags applied to every taggable resource in this module, in addition to the provider's default_tags."
  type        = map(string)
  default     = {}
}
