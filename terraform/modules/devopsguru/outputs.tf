output "boundary_tag" {
  description = "Tag (key and value) that puts a resource inside the DevOps Guru boundary. The root adds it to every module's tags."
  value       = { (local.boundary_key) = local.boundary_value }
}
