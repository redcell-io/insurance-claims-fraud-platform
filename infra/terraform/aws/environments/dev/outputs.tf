# terraform output only shows root-level outputs, not a child module's
# own outputs, unless the root re-exposes them like this.
output "instance_public_ip" {
  value       = module.instance.instance_public_ip
  description = "SSH to ubuntu@<this>. REST API: http://<this>:8080/v1/claims. Prometheus: http://<this>:9090."
}

output "instance_id" {
  value = module.instance.instance_id
}

output "ssh_command" {
  value = module.instance.ssh_command
}
