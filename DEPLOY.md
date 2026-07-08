# Push-to-deploy (dev)

## What this does

A push to the `development` branch of `addskills/todayrich-wp` fires a Cloud
Build trigger. The trigger builds the WordPress image (theme + plugin baked
in, same Dockerfile shape as the `terraform apply` build), pushes it to
Artifact Registry under the moving `:development` tag (and a `:<short-sha>`
tag), then SSHes into the existing dev VM over IAP and runs:

```
docker compose -f docker-compose.prod.yml pull wordpress
docker compose -f docker-compose.prod.yml up -d wordpress
```

This is an in-place deploy. The VM is not recreated, and Terraform is not run
by the pipeline. Terraform state stays local and is only touched when you run
`terraform apply` yourself.

## One-time setup: connect the GitHub repo to Cloud Build

Before the first `terraform apply` that creates the trigger, the GitHub repo
must be connected to Cloud Build. This is a one-time browser OAuth flow and
cannot be scripted or run headlessly.

Console path: Cloud Build > Triggers > Connect Repository > GitHub. Sign in
and authorize the `addskills/todayrich-wp` repository.

If this step is skipped, `terraform apply` fails when it tries to create the
`google_cloudbuild_trigger` resource, because the classic `github {}` trigger
block requires the GitHub App connection to already exist.

## Apply the infra changes

```
cd environments/dev
terraform apply
```

This creates the dedicated deployer service account, its IAM bindings, and
the Cloud Build trigger, and rolls the VM's baseline image onto the
`:development` tag (same tag the pipeline will push to afterward).

## Deploy

```
git push origin development
```

The trigger fires, builds and pushes the image, and deploys it to the dev VM
in place. Watch it in the console under Cloud Build > History, or:

```
gcloud builds list --project=<project_id> --limit=5
```

## Rollback

Two options:

- Re-push a previous commit to `development` (revert or reset and force-push,
  per your usual git workflow) to trigger a fresh build/deploy of that code.
- SSH to the VM and pull a specific `:<short-sha>` tag directly, bypassing the
  trigger:

  ```
  gcloud compute ssh todayrich-dev --zone=<zone> --project=<project_id> --tunnel-through-iap
  cd /opt/todayrich
  sudo docker compose -f docker-compose.prod.yml pull   # or edit .env's WP_IMAGE tag first
  sudo docker compose -f docker-compose.prod.yml up -d wordpress
  ```

  To pin to a specific sha, edit `WP_IMAGE` in `/opt/todayrich/.env` on the VM
  to end in `:<short-sha>` instead of `:development` before pulling. This
  edit does not survive a VM recreate; it is a manual rollback only.

## Known follow-up: Telegram

The module and compose file only wire Stripe secrets (`STRIPE_SECRET_KEY`,
`STRIPE_PUBLISHABLE_KEY`, `STRIPE_WEBHOOK_SECRET`) into the VM today.
Telegram stays in demo mode on GCP until `TELEGRAM_*` variables are added to
`modules/todayrich/variables.tf`, `startup.sh.tpl`, and
`files/docker-compose.prod.yml`. Not part of this pipeline change.
