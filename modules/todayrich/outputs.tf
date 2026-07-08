output "static_ip" {
  description = "Static external IP. Point the domain's DNS A record at this."
  value       = google_compute_address.static.address
}

output "site_url" {
  description = "Public site URL once DNS + cert are in place."
  value       = "https://${var.domain}"
}

output "dns_record" {
  description = "DNS A record to create at your DNS provider."
  value       = "${var.domain}  A  ${google_compute_address.static.address}"
}

output "image" {
  description = "Artifact Registry image the VM runs."
  value       = local.image
}

output "ssh_command" {
  description = "SSH into the VM."
  value       = "gcloud compute ssh ${google_compute_instance.vm.name} --zone=${var.zone} --project=${var.project_id}"
}

output "trigger_name" {
  description = "Push-to-deploy Cloud Build trigger name."
  value       = google_cloudbuild_trigger.deploy.name
}

output "deployer_service_account" {
  description = "Service account email used by the push-to-deploy trigger."
  value       = google_service_account.deployer.email
}
