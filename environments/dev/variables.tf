variable "project_id" {
  type        = string
  description = "Existing GCP project ID (billing enabled)."
}

variable "region" {
  type    = string
  default = "asia-southeast1"
}

variable "zone" {
  type    = string
  default = "asia-southeast1-a"
}

variable "machine_type" {
  type    = string
  default = "e2-small"
}

variable "domain" {
  type    = string
  default = "todayrich.dev.deployxtoy.com"
}

variable "acme_email" {
  type        = string
  description = "Email for Let's Encrypt registration."
}

variable "wp_admin_user" {
  type    = string
  default = "admin"
}

variable "wp_admin_password" {
  type      = string
  sensitive = true
}

variable "wp_admin_email" {
  type = string
}

variable "stripe_secret_key" {
  type      = string
  sensitive = true
}

variable "stripe_publishable_key" {
  type      = string
  sensitive = true
}

variable "stripe_webhook_secret" {
  type      = string
  sensitive = true
  default   = ""
}
