#!/usr/bin/env bash
# VM startup script (runs as root on first boot and every boot).
# NOTE: no `set -x` — it would print Stripe keys to the serial console.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
APP_DIR=/opt/todayrich

# --- Docker ---
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi

mkdir -p "$APP_DIR"
cd "$APP_DIR"

# --- Fetch runtime config from instance metadata ---
md() {
  curl -s -H "Metadata-Flavor: Google" \
    "http://metadata.google.internal/computeMetadata/v1/instance/attributes/$1"
}
md compose   > "$APP_DIR/docker-compose.prod.yml"
md caddyfile > "$APP_DIR/Caddyfile"

# --- Authenticate Docker to Artifact Registry with the VM's SA token ---
TOKEN=$(curl -s -H "Metadata-Flavor: Google" \
  "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
  | grep -o '"access_token":"[^"]*' | cut -d'"' -f4)
echo "$TOKEN" | docker login -u oauth2accesstoken --password-stdin "https://${ar_host}"

# --- Runtime env consumed by docker compose ---
cat > "$APP_DIR/.env" <<EOF
WP_IMAGE=${image}
SITE_DOMAIN=${domain}
ACME_EMAIL=${acme_email}
STRIPE_SECRET_KEY=${stripe_secret_key}
STRIPE_PUBLISHABLE_KEY=${stripe_publishable_key}
STRIPE_WEBHOOK_SECRET=${stripe_webhook_secret}
EOF
chmod 600 "$APP_DIR/.env"

COMPOSE="docker compose -f docker-compose.prod.yml"

# --- Pull the app image and start the stack ---
$COMPOSE pull
$COMPOSE up -d

# --- One-time WordPress install (guarded so reboots do not reinstall) ---
if [ ! -f "$APP_DIR/.installed" ]; then
  # wait for the database
  for _ in $(seq 1 60); do
    if $COMPOSE exec -T db healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1; then
      break
    fi
    sleep 5
  done
  # wait for the wordpress container to seed the html volume (theme/plugin land here)
  for _ in $(seq 1 60); do
    if $COMPOSE exec -T wordpress test -f /var/www/html/wp-settings.php >/dev/null 2>&1; then
      break
    fi
    sleep 5
  done

  $COMPOSE run --rm wpcli core install \
    --url="https://${domain}" --title="Today Rich" \
    --admin_user="${wp_admin_user}" \
    --admin_password="${wp_admin_password}" \
    --admin_email="${wp_admin_email}" \
    --skip-email
  $COMPOSE run --rm wpcli theme activate todayrich
  $COMPOSE run --rm wpcli plugin activate todayrich-membership

  # Pretty permalinks are required for the /wp-json/ REST routes the theme's
  # Stripe checkout buttons hit; wp core install leaves this as plain.
  $COMPOSE run --rm wpcli rewrite structure '/%postname%/' --hard
  $COMPOSE run --rm wpcli rewrite flush --hard

  touch "$APP_DIR/.installed"
fi
