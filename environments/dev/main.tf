terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
  # Local state (per the decision to keep state local). Each environment
  # directory has its own terraform.tfstate.
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

module "todayrich" {
  source = "../../modules/todayrich"

  environment = "dev"
  # App repo sits beside this infra repo: <parent>/todayrich
  app_source_dir         = "${path.root}/../../../todayrich"
  project_id             = var.project_id
  region                 = var.region
  zone                   = var.zone
  machine_type           = var.machine_type
  domain                 = var.domain
  acme_email             = var.acme_email
  wp_admin_user          = var.wp_admin_user
  wp_admin_password      = var.wp_admin_password
  wp_admin_email         = var.wp_admin_email
  stripe_secret_key      = var.stripe_secret_key
  stripe_publishable_key = var.stripe_publishable_key
  stripe_webhook_secret  = var.stripe_webhook_secret

  # Push-to-deploy: dev follows the moving `:development` tag so the Cloud
  # Build trigger's deploys are picked up by `docker compose pull` in place.
  # github_owner/github_repo/deploy_branch keep their module defaults
  # (addskills/todayrich-wp, "development").
  image_tag = "development"
}

output "static_ip" {
  value = module.todayrich.static_ip
}

output "image" {
  value = module.todayrich.image
}

output "site_url" {
  value = module.todayrich.site_url
}

output "dns_record" {
  value = module.todayrich.dns_record
}

output "ssh_command" {
  value = module.todayrich.ssh_command
}

output "trigger_name" {
  value = module.todayrich.trigger_name
}

output "deployer_service_account" {
  value = module.todayrich.deployer_service_account
}
