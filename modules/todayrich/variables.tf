variable "environment" {
  type        = string
  description = "Environment name (dev, staging, prod). Used to name resources."
}

variable "project_id" {
  type        = string
  description = "Existing GCP project ID to deploy into (billing enabled)."
}

variable "app_source_dir" {
  type        = string
  description = "Path to the todayrich application repo to package and ship to the VM."
}

variable "region" {
  type        = string
  description = "GCP region."
  default     = "asia-southeast1"
}

variable "zone" {
  type        = string
  description = "GCP zone."
  default     = "asia-southeast1-a"
}

variable "machine_type" {
  type        = string
  description = "Compute Engine machine type."
  default     = "e2-small"
}

variable "domain" {
  type        = string
  description = "Domain for HTTPS (Caddy issues a Let's Encrypt cert for it). Point an A record at the static IP output after apply."
}

variable "acme_email" {
  type        = string
  description = "Email for Let's Encrypt/ACME registration."
}

variable "wp_admin_user" {
  type        = string
  description = "WordPress admin username created on first boot."
  default     = "admin"
}

variable "wp_admin_password" {
  type        = string
  sensitive   = true
  description = "WordPress admin password created on first boot."
}

variable "wp_admin_email" {
  type        = string
  description = "WordPress admin email created on first boot."
}

variable "stripe_secret_key" {
  type        = string
  sensitive   = true
  description = "Stripe secret key (test)."
}

variable "stripe_publishable_key" {
  type        = string
  sensitive   = true
  description = "Stripe publishable key (test)."
}

variable "stripe_webhook_secret" {
  type        = string
  sensitive   = true
  default     = ""
  description = "Stripe webhook signing secret (whsec_...). Optional; enables member recording."
}

# --- Push-to-deploy (Cloud Build trigger) ---

variable "image_tag" {
  type        = string
  default     = "latest"
  description = "Tag applied to the baseline image the terraform build step pushes. Environments wired for push-to-deploy set this to a stable/moving tag (e.g. \"development\") so `docker compose pull` on the VM picks up new builds from the Cloud Build trigger without a new tag or VM recreate."
}

variable "github_owner" {
  type        = string
  default     = "addskills"
  description = "GitHub org/user that owns the application repo the push-to-deploy trigger watches."
}

variable "github_repo" {
  type        = string
  default     = "todayrich-wp"
  description = "GitHub repository name the push-to-deploy trigger watches."
}

variable "deploy_branch" {
  type        = string
  default     = "development"
  description = "Branch that fires the push-to-deploy Cloud Build trigger. Also used as the moving Artifact Registry tag pushed by that trigger."
}
