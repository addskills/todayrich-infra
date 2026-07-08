terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.6.0" # 2.6.0+ supports ** glob in excludes (doublestar)
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}

locals {
  name    = "todayrich-${var.environment}"
  ar_host = "${var.region}-docker.pkg.dev"
  # Repo path without a tag, reused by the Cloud Build trigger substitution.
  image_repo = "${local.ar_host}/${var.project_id}/${local.name}/wordpress"
  # var.image_tag is a stable/moving tag (e.g. "development") so that both the
  # baseline `terraform apply` build below and the push-to-deploy Cloud Build
  # trigger publish to the same tag, and the VM's `docker compose pull` picks
  # up new builds without a VM recreate.
  image = "${local.image_repo}:${var.image_tag}"
}

# --- APIs ---
resource "google_project_service" "compute" {
  service            = "compute.googleapis.com"
  disable_on_destroy = false
}

resource "google_project_service" "artifactregistry" {
  service            = "artifactregistry.googleapis.com"
  disable_on_destroy = false
}

resource "google_project_service" "cloudbuild" {
  service            = "cloudbuild.googleapis.com"
  disable_on_destroy = false
}

# Needed for the deploy trigger's SSH-over-IAP step to open a tunnel.
resource "google_project_service" "iap" {
  service            = "iap.googleapis.com"
  disable_on_destroy = false
}

data "google_project" "this" {}

data "google_compute_default_service_account" "default" {
  depends_on = [google_project_service.compute]
}

# --- Container image (theme + plugin baked in) ---

# Hash the app content (nothing is uploaded) purely to detect changes and
# retrigger the baseline build below on `terraform apply`. The image tag
# itself now comes from var.image_tag, not this hash, so the moving tag the
# VM/CD pipeline rely on stays stable across applies.
data "archive_file" "app_hash" {
  type        = "zip"
  source_dir  = var.app_source_dir
  output_path = "${path.module}/.build/${local.name}-hash.zip"
  excludes    = [".git/**", ".git", ".env"]
}

resource "google_artifact_registry_repository" "repo" {
  location      = var.region
  repository_id = local.name
  format        = "DOCKER"
  depends_on    = [google_project_service.artifactregistry]
}

# The VM's SA pulls the image (writer is a superset of reader; this SA is also
# the default Cloud Build identity on newer projects, so it may push too).
resource "google_artifact_registry_repository_iam_member" "compute_sa" {
  location   = google_artifact_registry_repository.repo.location
  repository = google_artifact_registry_repository.repo.repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${data.google_compute_default_service_account.default.email}"
}

# Legacy Cloud Build service account (used as build identity on older projects).
resource "google_artifact_registry_repository_iam_member" "cloudbuild_sa" {
  location   = google_artifact_registry_repository.repo.location
  repository = google_artifact_registry_repository.repo.repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${data.google_project.this.number}@cloudbuild.gserviceaccount.com"
}

# On newer projects the build runs as the default compute SA, which needs to
# write build logs.
resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${data.google_compute_default_service_account.default.email}"
}

# Build + push via Cloud Build. Re-runs whenever the app content hash changes
# (the tag itself is stable, see local.image above).
resource "null_resource" "build" {
  triggers = {
    app_hash = data.archive_file.app_hash.output_md5
  }

  provisioner "local-exec" {
    command = join(" ", [
      "gcloud builds submit ${var.app_source_dir}",
      "--project=${var.project_id}",
      "--config=${path.module}/cloudbuild.yaml",
      "--ignore-file=${path.module}/.gcloudignore",
      "--substitutions=_IMAGE=${local.image}",
    ])
  }

  depends_on = [
    google_project_service.cloudbuild,
    google_artifact_registry_repository.repo,
    google_artifact_registry_repository_iam_member.compute_sa,
    google_artifact_registry_repository_iam_member.cloudbuild_sa,
    google_project_iam_member.build_logs,
  ]
}

# --- Networking ---

resource "google_compute_address" "static" {
  name       = "${local.name}-ip"
  region     = var.region
  depends_on = [google_project_service.compute]
}

resource "google_compute_firewall" "web" {
  name    = "${local.name}-allow-web"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = [local.name]
  depends_on    = [google_project_service.compute]
}

resource "google_compute_firewall" "ssh" {
  name    = "${local.name}-allow-ssh"
  network = "default"

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # 0.0.0.0/0 already covers IAP's SSH relay range (35.235.240.0/20), so the
  # deploy trigger's `gcloud compute ssh --tunnel-through-iap` step (see the
  # google_cloudbuild_trigger.deploy resource below) works without a separate
  # firewall rule.
  source_ranges = ["0.0.0.0/0"]
  target_tags   = [local.name]
  depends_on    = [google_project_service.compute]
}

# --- VM ---

resource "google_compute_instance" "vm" {
  name         = local.name
  machine_type = var.machine_type
  zone         = var.zone
  tags         = [local.name]

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 20
    }
  }

  network_interface {
    network = "default"
    access_config {
      nat_ip = google_compute_address.static.address
    }
  }

  metadata = {
    # Runtime config delivered as literal files (no Terraform templating, so
    # compose ${VARS} and $$ escapes survive intact).
    compose   = file("${path.module}/files/docker-compose.prod.yml")
    caddyfile = file("${path.module}/files/Caddyfile")

    startup-script = templatefile("${path.module}/startup.sh.tpl", {
      image                  = local.image
      ar_host                = local.ar_host
      domain                 = var.domain
      acme_email             = var.acme_email
      wp_admin_user          = var.wp_admin_user
      wp_admin_password      = var.wp_admin_password
      wp_admin_email         = var.wp_admin_email
      stripe_secret_key      = var.stripe_secret_key
      stripe_publishable_key = var.stripe_publishable_key
      stripe_webhook_secret  = var.stripe_webhook_secret
    })
  }

  service_account {
    email  = data.google_compute_default_service_account.default.email
    scopes = ["cloud-platform"]
  }

  # Boot only after the image is built + pushed and pull access is granted.
  depends_on = [
    google_project_service.compute,
    null_resource.build,
    google_artifact_registry_repository_iam_member.compute_sa,
  ]
}

# --- Push-to-deploy (Cloud Build trigger) ---
#
# A push to var.deploy_branch on GitHub `${var.github_owner}/${var.github_repo}`
# builds the WordPress image (same Dockerfile shape as cloudbuild.yaml above)
# and deploys it in place to this VM via `docker compose pull && up -d`,
# without recreating the VM or running Terraform.
#
# ONE-TIME MANUAL STEP REQUIRED before `terraform apply` can create the
# trigger below: connect the GitHub repo to Cloud Build. Console: Cloud Build
# > Triggers > Connect Repository > GitHub, then authorize
# `${var.github_owner}/${var.github_repo}`. This is a browser OAuth flow and
# cannot be scripted/headless; the classic `github {}` trigger block requires
# that connection to already exist. See DEPLOY.md at the repo root.

# Dedicated SA for the trigger, instead of relying on the default Cloud Build
# identity, so the deploy pipeline's permissions are explicit and auditable.
resource "google_service_account" "deployer" {
  account_id   = "${local.name}-deployer"
  display_name = "todayrich ${var.environment} Cloud Build deployer"
}

# Push the built image to Artifact Registry.
resource "google_artifact_registry_repository_iam_member" "deployer_ar_writer" {
  location   = google_artifact_registry_repository.repo.location
  repository = google_artifact_registry_repository.repo.repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.deployer.email}"
}

# Manage the VM (required for `gcloud compute ssh`/`compute instances` calls).
resource "google_project_iam_member" "deployer_instance_admin" {
  project = var.project_id
  role    = "roles/compute.instanceAdmin.v1"
  member  = "serviceAccount:${google_service_account.deployer.email}"
}

# Act as the VM's service account so the deployer can SSH into it.
resource "google_service_account_iam_member" "deployer_act_as_vm_sa" {
  service_account_id = data.google_compute_default_service_account.default.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.deployer.email}"
}

# SSH to the VM over the Identity-Aware Proxy tunnel (no public SSH exposure
# needed for the deploy step itself).
resource "google_project_iam_member" "deployer_iap_tunnel" {
  project = var.project_id
  role    = "roles/iap.tunnelResourceAccessor"
  member  = "serviceAccount:${google_service_account.deployer.email}"
}

# Required by Cloud Build whenever a trigger runs under a custom service
# account (it must be able to write its own build logs).
resource "google_project_iam_member" "deployer_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.deployer.email}"
}

# A trigger that runs under a custom service account requires the Cloud Build
# service agent to be able to mint tokens for that account, otherwise builds
# fail to start. The agent is created when the Cloud Build API is enabled.
resource "google_service_account_iam_member" "cloudbuild_agent_act_as_deployer" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-cloudbuild.iam.gserviceaccount.com"
  depends_on         = [google_project_service.cloudbuild]
}

locals {
  # Delivered to the VM (base64) by the deploy step and run with sudo. Pulls
  # the new image, recreates the wordpress service, then force-syncs the baked-in
  # theme + plugin from the image (/usr/src/wordpress) into the persistent
  # /var/www/html volume. The wordpress entrypoint only seeds an EMPTY volume,
  # so on redeploys it would otherwise keep the old theme/plugin code.
  deploy_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    cd /opt/todayrich

    # The boot-time Artifact Registry docker login expires (~1h), so refresh it
    # with the VM service account token before pulling.
    TOKEN=$(curl -s -H "Metadata-Flavor: Google" "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" | grep -o '"access_token":"[^"]*' | cut -d'"' -f4)
    echo "$TOKEN" | docker login -u oauth2accesstoken --password-stdin "https://${local.ar_host}"

    # The VM booted before the switch to the :development tag, so its .env may
    # still pin an old image hash. Force the moving tag before pulling.
    if grep -q '^WP_IMAGE=' .env; then
      sed -i "s#^WP_IMAGE=.*#WP_IMAGE=${local.image}#" .env
    else
      echo "WP_IMAGE=${local.image}" >> .env
    fi

    C="docker compose -f docker-compose.prod.yml"
    $C pull wordpress
    $C up -d wordpress
    for _ in $(seq 1 30); do
      $C exec -T wordpress test -f /var/www/html/wp-settings.php && break || sleep 2
    done
    $C exec -T wordpress bash -c 'rm -rf /var/www/html/wp-content/themes/todayrich /var/www/html/wp-content/plugins/todayrich-membership && cp -r /usr/src/wordpress/wp-content/themes/todayrich /var/www/html/wp-content/themes/ && cp -r /usr/src/wordpress/wp-content/plugins/todayrich-membership /var/www/html/wp-content/plugins/'
    $C restart wordpress
  EOT
}

# Inline build (no filename) so the application repo needs no build/infra
# files of its own; mirrors cloudbuild.yaml's Dockerfile-generation step, then
# adds push + in-place deploy.
resource "google_cloudbuild_trigger" "deploy" {
  name = "${local.name}-deploy"
  # Classic GitHub App connections (the `github {}` block below) are only
  # supported at the "global" location; this is not a stylistic choice.
  location = "global"

  service_account = google_service_account.deployer.id

  github {
    owner = var.github_owner
    name  = var.github_repo
    push {
      branch = "^${var.deploy_branch}$"
    }
  }

  build {
    substitutions = {
      _IMAGE = local.image_repo
    }

    # Mandatory when a trigger runs under a custom (non-default) service account.
    options {
      logging = "CLOUD_LOGGING_ONLY"
    }

    # Generate the same Dockerfile as cloudbuild.yaml. The build context is
    # the triggering app-repo checkout, so these COPY paths resolve.
    step {
      name = "bash"
      args = [
        "-c",
        <<-EOT
        cat > Dockerfile <<'DOCKER'
        FROM wordpress:6.8-php8.3-apache
        COPY wp-content/themes/todayrich /usr/src/wordpress/wp-content/themes/todayrich
        COPY wp-content/plugins/todayrich-membership /usr/src/wordpress/wp-content/plugins/todayrich-membership
        DOCKER
        EOT
      ]
    }

    step {
      name = "gcr.io/cloud-builders/docker"
      args = ["build", "-t", "$_IMAGE:${var.deploy_branch}", "-t", "$_IMAGE:$SHORT_SHA", "."]
    }

    step {
      name = "gcr.io/cloud-builders/docker"
      args = ["push", "$_IMAGE:${var.deploy_branch}"]
    }

    step {
      name = "gcr.io/cloud-builders/docker"
      args = ["push", "$_IMAGE:$SHORT_SHA"]
    }

    # In-place deploy: SSH to the existing VM over IAP and roll the
    # `wordpress` service onto the freshly-pushed moving tag. `-f
    # docker-compose.prod.yml` matches the compose filename startup.sh.tpl
    # writes to /opt/todayrich on the VM.
    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      args = [
        "-c",
        <<-EOT
        gcloud compute ssh ${google_compute_instance.vm.name} --zone=${var.zone} --project=${var.project_id} --tunnel-through-iap --quiet --command="echo ${base64encode(local.deploy_script)} | base64 --decode | sudo tee /tmp/tr_deploy.sh >/dev/null && sudo bash /tmp/tr_deploy.sh; rc=\$?; sudo rm -f /tmp/tr_deploy.sh; exit \$rc"
        EOT
      ]
    }
  }

  depends_on = [
    google_project_service.iap,
    google_artifact_registry_repository_iam_member.deployer_ar_writer,
    google_project_iam_member.deployer_instance_admin,
    google_service_account_iam_member.deployer_act_as_vm_sa,
    google_project_iam_member.deployer_iap_tunnel,
    google_project_iam_member.deployer_log_writer,
    google_service_account_iam_member.cloudbuild_agent_act_as_deployer,
    google_compute_instance.vm,
  ]
}
