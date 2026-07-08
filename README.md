# todayrich-infra

Terraform IaC for deploying the **todayrich** WordPress demo to GCP. Kept as its
own repo, separate from the application repo. One Compute Engine VM per environment
runs the app container behind Caddy (automatic HTTPS). State is local, one state
file per environment directory.

## How it works

1. **Build**: Cloud Build bakes the theme + plugin into a WordPress image and
   pushes it to **Artifact Registry**. The Dockerfile is generated inside
   `modules/todayrich/cloudbuild.yaml`, so the application repo stays free of any
   build/infra files. `terraform apply` tags the baseline image with
   `var.image_tag` (default `latest`) and rebuilds it whenever the app content
   hash changes. Environments wired for push-to-deploy (dev uses
   `image_tag = "development"`) share that same moving tag with a Cloud Build
   trigger, so a `git push` also produces a new image under the same tag. See
   `DEPLOY.md` for the push-to-deploy pipeline.
2. **Provision**: Terraform creates the Artifact Registry repo, a static IP,
   firewall rules, and the VM.
3. **Run**: the VM's startup script authenticates Docker to Artifact Registry with
   the VM service account, pulls the image, writes `.env` + the compose/Caddy config
   (delivered via instance metadata), and runs `docker compose up -d`.

## Layout

```
modules/todayrich/     reusable module: Artifact Registry, VM, IP, firewall, build, startup
  cloudbuild.yaml      Cloud Build config (generates the Dockerfile, builds + pushes)
  files/               docker-compose.prod.yml + Caddyfile shipped to the VM
environments/dev/      dev environment (local state, own tfvars)
```

Add `environments/staging`, `environments/prod` later by copying `environments/dev`
and changing the `environment` name, `domain`, and tfvars.

## App repo location

The build packages the application from `app_source_dir`, which defaults to the
sibling checkout `../todayrich`. Clone the app repo next to this one, or override
`app_source_dir` in the module call.

## Prerequisites (one-time, run these yourself)

```sh
brew install --cask google-cloud-sdk
brew install terraform
gcloud auth login
gcloud auth application-default login   # Terraform reads these credentials
gcloud config set project <PROJECT_ID>
```

## Deploy dev

```sh
cd environments/dev
cp terraform.tfvars.example terraform.tfvars   # fill in project + Stripe test keys
terraform init
terraform apply
```

After apply, note the `static_ip` output and create the DNS record:

```
todayrich.dev.deployxtoy.com  A  <static_ip>
```

`terraform apply` builds + pushes the image (Cloud Build), then provisions. Once
DNS resolves, Caddy issues the TLS cert automatically (a few minutes). The site
comes up at the `site_url` output. First boot also runs the one-time WordPress
install and activates the theme + plugin.

Note: the build runs via Cloud Build (no local Docker needed). On some projects
the build identity is the default compute service account, on others the legacy
`cloudbuild` service account — both are granted Artifact Registry writer here.

## Teardown

```sh
cd environments/dev
terraform destroy
```
