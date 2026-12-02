#!/bin/bash
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
. "$SCRIPT_DIR/lib/paths.sh"
KEYS_FILE="$SECRETS_DIR/vault-keys.json"

. "$SCRIPT_DIR/lib/env.sh"
. "$SCRIPT_DIR/lib/vault-tokens.sh"
. "$SCRIPT_DIR/lib/network.sh"
. "$SCRIPT_DIR/lib/keycloak-sync.sh"

cd "$PROJECT_DIR"

# Refresh APP_VERSION every start so a `git pull` to a newer tag is reflected
# in the dashboard without re-running install.sh. Exported so docker compose
# substitutes it ahead of any stale value in .env.
export APP_VERSION="$(detect_app_version "$PROJECT_DIR")"

echo "============================================"
echo "  Stargate - Starting Services ($APP_VERSION)"
echo "============================================"
echo ""

# Check if installation was completed
if [ ! -f "$KEYS_FILE" ]; then
  echo "ERROR: Installation not completed."
  echo "Please run: ./scripts/install.sh"
  exit 1
fi

# Check for required commands
if ! command -v docker &> /dev/null; then
  echo "ERROR: Docker is not installed."
  echo "Please run: ./scripts/install.sh"
  exit 1
fi

if ! command -v jq &> /dev/null; then
  echo "ERROR: jq is not installed."
  echo "Please install jq (e.g. 'sudo dnf install jq' or 'sudo apt install jq')."
  exit 1
fi

if ! STARGATE_SOURCE_ONLY=1 bash -c 'set -eo pipefail; source "$1/install.sh"; regenerate_env_file' _ "$SCRIPT_DIR"; then
  echo "WARNING: could not regenerate $ENV_FILE from $CONFIG_FILE - starting with the existing one." >&2
fi

if ! STARGATE_SOURCE_ONLY=1 bash -c 'set -eo pipefail; source "$1/install.sh"; load_customer_config > /dev/null; generate_tls_cert' _ "$SCRIPT_DIR"; then
  echo "WARNING: could not refresh the TLS certificate in $TLS_DIR - starting with the existing one." >&2
fi

# Recreate every container, all profiles included, before Vault is unsealed. After a
# network config change compose otherwise keeps stale network IDs and drops DNS aliases.
# `tools` only parks the migration image; an unreachable registry must not fail the bring-up.
STACK_PROFS=()
ALL_PROFS="$(compose config --profiles)"
for p in $(grep -vx tools <<<"$ALL_PROFS" || true); do STACK_PROFS+=(--profile "$p"); done
compose "${STACK_PROFS[@]}" up --no-start --force-recreate --remove-orphans
compose --profile tools up --no-start stalwart-migrate >/dev/null 2>&1 \
  || echo "WARNING: the stalwart-migrate container was not parked; a first migration may have to pull its image." >&2

# Start infrastructure first
echo "Starting infrastructure services..."
compose up -d postgres vault seaweedfs

# Wait for Vault to be ready and unseal it
echo "Waiting for Vault to start..."
UNSEAL_KEY_1=$(jq -r '.unseal_keys_b64[0]' "$KEYS_FILE")
UNSEAL_KEY_2=$(jq -r '.unseal_keys_b64[1]' "$KEYS_FILE")
UNSEAL_KEY_3=$(jq -r '.unseal_keys_b64[2]' "$KEYS_FILE")

MAX_ATTEMPTS=30
ATTEMPT=0
VAULT_UNSEALED=false

while [ "$ATTEMPT" -lt "$MAX_ATTEMPTS" ]; do
  ATTEMPT=$((ATTEMPT + 1))

  # Check if Vault container is running and responsive
  # vault status exits 0=unsealed, 1=error, 2=sealed
  STATUS_EXIT=$(docker exec stargate-vault vault status > /dev/null 2>&1; echo $?)
  if [ "$STATUS_EXIT" -eq 1 ] || [ "$STATUS_EXIT" -eq 125 ] || [ "$STATUS_EXIT" -eq 126 ] || [ "$STATUS_EXIT" -eq 127 ]; then
    echo "  Vault not ready yet (attempt $ATTEMPT/$MAX_ATTEMPTS)..."
    sleep 2
    continue
  fi

  # Check if already unsealed
  if docker exec stargate-vault vault status 2>/dev/null | grep -q "Sealed.*false"; then
    VAULT_UNSEALED=true
    break
  fi

  # Keys go in on stdin (`key=-`), so no process argv carries one -- neither
  # `docker exec` nor the vault CLI inside the container. `vault operator unseal`
  # has no stdin form: `-` is taken as the key itself.
  echo "  Unsealing Vault (attempt $ATTEMPT/$MAX_ATTEMPTS)..."
  for key in "$UNSEAL_KEY_1" "$UNSEAL_KEY_2" "$UNSEAL_KEY_3"; do
    printf '%s' "$key" | docker exec -i stargate-vault \
      vault write sys/unseal key=- > /dev/null 2>&1 || true
  done

  # Verify unseal succeeded
  if docker exec stargate-vault vault status 2>/dev/null | grep -q "Sealed.*false"; then
    VAULT_UNSEALED=true
    break
  fi

  sleep 2
done

if [ "$VAULT_UNSEALED" = true ]; then
  echo "Vault unsealed successfully!"
else
  echo "ERROR: Failed to unseal Vault after $MAX_ATTEMPTS attempts."
  echo "Check Vault logs: docker compose logs vault"
  exit 1
fi

# Must precede `compose up -d` -- see lib/vault-tokens.sh. A failure here is not
# fatal to the unit: the services that need no token still come up, which keeps
# the box diagnosable and stops a transient fault becoming a greenboot rollback.
echo ""
echo "Provisioning per-service Vault tokens..."
if ! ensure_service_tokens; then
  echo "WARNING: could not provision per-service Vault tokens." >&2
  echo "  Vault-backed services will fail to start until this is resolved." >&2
  echo "  Check: docker compose logs vault-init" >&2
fi

echo ""
echo "Checking the Keycloak client sync account..."
if ! ensure_keycloak_sync_client; then
  echo "WARNING: could not provision the Keycloak client $KEYCLOAK_SYNC_CLIENT_ID." >&2
  echo "  Keycloak redirect URIs will not follow address changes until this is resolved." >&2
fi

# Migrate a waiting 0.16 Stalwart store before 1.x starts. Fatal on purpose: a failed unit turns
# the first boot after a bootc switch RED and rolls back.
echo ""
echo "Checking the Stalwart store..."
MIGRATE_RC=0
"$SCRIPT_DIR/stalwart-migrate.sh" auto || MIGRATE_RC=$?
if [ "$MIGRATE_RC" -ne 0 ]; then
  echo "ERROR: Stalwart store migration failed -- refusing to start the stack." >&2
  if [ "$MIGRATE_RC" -eq 4 ]; then
    # 1.x may hold the live store: 0.16 lacks every message since the cutover.
    echo "  Stalwart 1.x may hold mail that 0.16 lacks. Fix the cause shown above and restart:" >&2
    echo "  systemctl restart stargate." >&2
    if [ -e "${OSTREE_BOOTED:-/run/ostree-booted}" ]; then
      echo "  Until the first healthy boot after a bootc switch, a RED boot rolls back to 0.16 on" >&2
      echo "  its own; mail taken under 1.x then stays behind in stalwart_v1." >&2
    fi
  elif [ "$MIGRATE_RC" -eq 5 ]; then
    echo "  Another stalwart-migrate run holds the lock; restart once it ends: systemctl restart stargate" >&2
  elif [ -e "${OSTREE_BOOTED:-/run/ostree-booted}" ]; then   # booted from a bootc image
    echo "  The 0.16 store was NOT modified. On the first boot after a bootc switch the boot" >&2
    echo "  is marked RED and rolled back automatically; otherwise: bootc rollback" >&2
  else
    echo "  The 0.16 store was NOT modified. Go back to the previous release:" >&2
    echo "  ./scripts/update.sh --release <previous tag>" >&2
  fi
  exit 1
fi

# Start application services
echo ""
echo "Starting application services..."
# Re-seed default-role permissions only right after a copy into 1.x; set permanently, the
# variable would revert operator edits.
SEED_ROLES=0
if "$SCRIPT_DIR/stalwart-migrate.sh" seed-roles; then
  SEED_ROLES=1
  export STALWART_UPDATE_ROLE_PERMISSIONS=true
  # However this run ends (a failure, a stop or the start timeout): once 1.x has started on the
  # new copy it may hold mail.
  trap '"$SCRIPT_DIR/stalwart-migrate.sh" copy-started || true' EXIT
  trap 'exit 143' TERM
  trap 'exit 130' INT
fi
compose up -d
if [ "$SEED_ROLES" = 1 ]; then "$SCRIPT_DIR/stalwart-migrate.sh" seed-roles-done; fi

echo "Waiting for Stalwart provisioning to complete..."
docker wait stargate-stalwart-provision >/dev/null 2>&1 || true

stalwart_restarted=false
for port in 25 587 10026; do
  if ! stalwart_listening "$port"; then
    echo "Stalwart is not listening on ${port}; restarting it so provisioned listeners bind..."
    compose restart stalwart || echo "WARNING: could not restart stalwart" >&2
    stalwart_restarted=true
    break
  fi
done

if [ "$stalwart_restarted" = false ] && stalwart_restart_requested; then
  echo "Stalwart listener settings changed; restarting it so they apply..."
  compose restart stalwart || echo "WARNING: could not restart stalwart" >&2
fi

# The 0.16 relay route logins the copy could not carry. Not worth a rollback after 1.x has taken
# mail: the saved logins stay and the next bring-up retries.
"$SCRIPT_DIR/stalwart-migrate.sh" apply-relay-creds \
  || echo "WARNING: could not set the migrated relay route credentials; outbound relaying through them fails until the next start retries." >&2

# Start Dozzle if enabled. --force-recreate because `docker compose down`
# leaves inactive-profile containers holding the removed network's id, and a
# plain `up` would start them -> "network <id> not found". Optional component,
# so a failure here must not fail the unit and turn the boot greenboot-RED.
if [ -f "$CONFIG_FILE" ]; then
  DOZZLE_ENABLED_VALUE=$(read_env_var DOZZLE_ENABLED "$CONFIG_FILE")
  if [ "$DOZZLE_ENABLED_VALUE" = "true" ]; then
    echo "Starting Dozzle log viewer..."
    if ! compose --profile dozzle up -d --force-recreate dozzle oauth2-proxy; then
      echo "WARNING: Dozzle failed to start; continuing without it." >&2
    fi
  fi
fi

echo ""
echo "============================================"
echo "  Services Started"
echo "============================================"
echo ""

sleep 3
compose ps --format "table {{.Name}}\t{{.Status}}"

echo ""
echo "  Service URLs:"
echo "  -------------"
echo "  smimekeys-client:  http://localhost:8081"
echo "  policy:            http://localhost:8082"
echo "  irisagent:         http://localhost:8083"
echo "  mxengine:          http://localhost:8084"
echo ""
