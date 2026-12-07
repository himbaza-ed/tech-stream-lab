locals {
  # DevOps Guru only accepts tag keys that begin with "DevOps-Guru-" (any case).
  # Resources opt in by carrying this tag; the root puts it in every module's
  # `tags`, so the ALB, ASG, instances and remediation Lambda all carry it.
  boundary_key   = "DevOps-Guru-${var.name}"
  boundary_value = var.name
}

# Tells DevOps Guru which resources to analyse: everything tagged with the
# boundary key above. Enabling this is what turns DevOps Guru on for the stack.
resource "aws_devopsguru_resource_collection" "this" {
  type = "AWS_TAGS"

  tags {
    app_boundary_key = local.boundary_key
    tag_values       = [local.boundary_value]
  }
}
