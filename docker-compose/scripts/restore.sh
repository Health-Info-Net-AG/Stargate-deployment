#!/bin/bash
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
. "$SCRIPT_DIR/lib/paths.sh"
INVOCATION_DIR="$PWD"  # caller's working directory, captured before the cd below

# Shared helpers (use SCRIPT_DIR/PROJECT_DIR defined above).
. "$SCRIPT_DIR/lib/systemd.sh"
. "$SCRIPT_DIR/lib/docker.sh"
. "$SCRIPT_DIR/lib/env.sh"
. "$SCRIPT_DIR/lib/vault-tokens.sh"  # needs SECRETS_DIR/ENV_FILE from paths.sh
. "$SCRIPT_DIR/lib/vault-kv.sh"
. "$SCRIPT_DIR/init-data-layout.sh"   # defines init_data_layout (does not auto-run when sourced)

# Detect distribution / package manager (sets DIST_ID, PKGMGR).
detect_distro

cd "$PROJECT_DIR"

# Create the /var/data layout (secrets/, tls/, keycloak/, apisix/, backups/,
# and the per-service data dirs) before anything writes into it or any
# `compose up` auto-creates them as root. Idempotent -- safe to run before the
# archive's config/secrets are copied in.
init_data_layout

# Wipe the service-state dirs that restore re-populates from the archive so a
# restore onto an ALREADY-INSTALLED machine (e.g. a bootc appliance that
# fresh-installed on first boot) re-initializes them cleanly instead of
# colliding. Validated failures without this: Vault cannot be unsealed with the
# backup's keys against install-generated storage (HTTP 400); pg_dumpall over
# existing databases/roles errors "already exists" and leaves stale data. No-op
# on a truly fresh machine. Runs as root; init_data_layout re-creates+re-owns.
reset_stateful_storage() {
  echo "  Resetting stateful storage (vault, postgres, seaweedfs, stalwart-migrate) for a clean re-import..."
  # stalwart-migrate's "migrated" record must not outlive the databases it describes.
  rm -rf "$DATA_DIR/vault" "$DATA_DIR/postgres" "$DATA_DIR/seaweedfs" "$DATA_DIR/stalwart-migrate" "$DATA_DIR/stalwart-migrate.discarding"
  init_data_layout
}

# ==============================================================================
# Usage
# ==============================================================================
usage() {
  echo "Usage: $0 [--yes|-y] [--config-only] <backup-file.tar.gz>"
  echo ""
  echo "Restore Stargate from a backup archive."
  echo ""
  echo "Arguments:"
  echo "  backup-file.tar.gz  Path to the backup archive (absolute or relative)"
  echo ""
  echo "Options:"
  echo "  --yes, -y            Skip the confirmation prompt (non-interactive use)"
  echo "  --config-only        Restore only customer-config.sh (and custom NTP sources)"
  echo "                       from any backup archive; nothing else is touched"
  echo ""
  echo "Examples:"
  echo "  $0 backups/20260130_143022.tar.gz"
  echo "  $0 --yes /root/stargate-backup.tar.gz"
  echo "  $0 --config-only backups/20260130_143022_config-only.tar.gz"
  echo ""
  echo "This script will:"
  echo "  1. Stop any running services"
  echo "  2. Extract and validate the backup"
  echo "  3. Restore customer configuration"
  echo "  4. Install Docker if needed"
  echo "  5. Start infrastructure services (PostgreSQL, Vault, MinIO)"
  echo "  6. Restore the database"
  echo "  7. Restore Vault keys and unseal"
  echo "  8. Start application services (via the 'stargate' systemd unit)"
  echo ""
  echo "WARNING: this REPLACES all data on this machine (Vault, PostgreSQL and"
  echo "         object storage are reset before the backup is re-imported)."
  echo ""
  exit 1
}

# Check arguments
ASSUME_YES=0
CONFIG_ONLY=0
BACKUP_FILE=""
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    --config-only) CONFIG_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) BACKUP_FILE="$arg" ;;
  esac
done
if [ -z "$BACKUP_FILE" ]; then usage; exit 1; fi

# Resolve the backup path. An absolute path is used as-is; otherwise try, in
# order: relative to the directory the command was run from, relative to the
# project root (the documented `backups/<file>` form), then the project's
# backups/ dir by bare filename.
if [[ "$BACKUP_FILE" = /* ]]; then
  :  # absolute, use as-is
elif [ -f "$INVOCATION_DIR/$BACKUP_FILE" ]; then
  BACKUP_FILE="$INVOCATION_DIR/$BACKUP_FILE"
elif [ -f "$PROJECT_DIR/$BACKUP_FILE" ]; then
  BACKUP_FILE="$PROJECT_DIR/$BACKUP_FILE"
elif [ -f "$BACKUP_DIR/$(basename "$BACKUP_FILE")" ]; then
  BACKUP_FILE="$BACKUP_DIR/$(basename "$BACKUP_FILE")"
fi

if [ ! -f "$BACKUP_FILE" ]; then
  echo "ERROR: Backup file not found: $BACKUP_FILE"
  echo "  Searched: $INVOCATION_DIR/, $PROJECT_DIR/, and $BACKUP_DIR/"
  exit 1
fi

echo "============================================"
echo "  Stargate Restore"
echo "============================================"
echo ""
echo "Backup file: $BACKUP_FILE"
echo ""

if [ "$ASSUME_YES" -ne 1 ] && [ "$CONFIG_ONLY" -ne 1 ]; then
  if [ ! -t 0 ]; then
    echo "ERROR: restore replaces ALL data on this machine and needs confirmation."
    echo "       Re-run with --yes for non-interactive use (e.g. dashboard/automation)."
    exit 1
  fi
  echo "WARNING: this REPLACES all data on this machine with the backup"
  echo "         (Vault, PostgreSQL and object storage are reset and re-imported)."
  printf "Type 'yes' to continue: "
  read -r reply
  [ "$reply" = "yes" ] || { echo "Aborted."; exit 1; }
fi

# install_docker() and setup_systemd_service() are provided by lib/ (sourced above).

# check_dependencies() is provided by lib/docker.sh (sourced above).

if [ "$CONFIG_ONLY" -ne 1 ]; then
  # ============================================================================
  # 1. Stop Running Services
  # ============================================================================
  echo "============================================"
  echo "  1. Stopping Running Services"
  echo "============================================"
  echo ""

  # Also ends a start still activating; stop.sh only stops the containers, hence `ps -aq` below.
  if command -v systemctl > /dev/null 2>&1; then
    case "$(systemctl is-active stargate 2>/dev/null || true)" in
      active|activating) echo "Stopping the stargate service..."; systemctl stop stargate || true ;;
    esac
  fi

  # Captured first: `grep -q` exits at its match and SIGPIPEs compose, which pipefail reads as no match.
  CONTAINER_IDS="$(compose ps -aq 2>/dev/null || true)"
  if [ -n "$CONTAINER_IDS" ]; then
    echo "Removing existing containers..."
    compose down --remove-orphans 2>/dev/null || true
    echo "  ✓ Services stopped"
  else
    echo "  - No running services found"
  fi
  echo ""

  # ============================================================================
  # 2. Check Dependencies
  # ============================================================================
  echo "============================================"
  echo "  2. Checking Dependencies"
  echo "============================================"
  echo ""
  check_dependencies
  echo "  ✓ All dependencies satisfied"
  echo ""
fi

# ==============================================================================
# 3. Extract and Validate Backup
# ==============================================================================
echo "============================================"
echo "  3. Extracting Backup"
echo "============================================"
echo ""

RESTORE_DIR=$(mktemp -d)
# The extracted archive holds the unseal keys, root token, WG private key and
# every KV secret in clear text. Clean it up on ANY exit, not only the three
# explicit paths below: a failure anywhere in the ~500 lines that follow would
# otherwise leave it all on disk indefinitely.
trap 'rm -rf "$RESTORE_DIR"' EXIT
echo "Extracting to: $RESTORE_DIR"

tar -xzf "$BACKUP_FILE" -C "$RESTORE_DIR"

# Find the backup subdirectory (timestamp folder). `|| true`: `head` closes the
# pipe early, which can SIGPIPE `find` and abort under `set -eo pipefail`; the
# empty-result case is handled by the check below.
BACKUP_CONTENT=$(find "$RESTORE_DIR" -mindepth 1 -maxdepth 1 -type d | head -1 || true)

if [ -z "$BACKUP_CONTENT" ]; then
  echo "ERROR: Invalid backup structure - no subdirectory found"
  rm -rf "$RESTORE_DIR"
  exit 1
fi

echo "  ✓ Backup extracted"

# Check manifest
if [ -f "$BACKUP_CONTENT/manifest.json" ]; then
  echo ""
  echo "Backup manifest:"
  # Display only -- don't let a malformed manifest abort restore under pipefail.
  jq . "$BACKUP_CONTENT/manifest.json" 2>/dev/null || cat "$BACKUP_CONTENT/manifest.json" || true
  echo ""

  BACKUP_VERSION=$(jq -r '.backup_version // "1.0"' "$BACKUP_CONTENT/manifest.json" 2>/dev/null || echo "1.0")
  if [ "$BACKUP_VERSION" != "2.0" ]; then
    echo "WARNING: Backup version $BACKUP_VERSION may not be fully compatible"
  fi

  SOURCE_VER=$(jq -r '.source_app_version // "unknown"' "$BACKUP_CONTENT/manifest.json" 2>/dev/null || echo "unknown")
  CURRENT_VER=$(detect_app_version "$PROJECT_DIR")
  if [ "$SOURCE_VER" != "unknown" ] && [ "$SOURCE_VER" != "$CURRENT_VER" ]; then
    echo "  NOTE: backup was taken on $SOURCE_VER; this appliance is $CURRENT_VER."
    echo "        Services will run their own schema migrations on first start after restore."
  fi
else
  echo "  - No manifest found (older backup format)"
fi

BACKUP_TYPE=$(jq -r '.backup_type // "full"' "$BACKUP_CONTENT/manifest.json" 2>/dev/null || echo "full")
if [ "$BACKUP_TYPE" = "config-only" ] && [ "$CONFIG_ONLY" -ne 1 ]; then
  echo "ERROR: this archive holds only the customer configuration."
  echo "  Restore it with: $0 --config-only $BACKUP_FILE"
  rm -rf "$RESTORE_DIR"
  exit 1
fi

# Validate required files
MISSING_FILES=()
[ ! -f "$BACKUP_CONTENT/config/customer-config.sh" ] && MISSING_FILES+=("customer-config.sh")
[ "$CONFIG_ONLY" -eq 1 ] || [ -f "$BACKUP_CONTENT/database/full_dump.sql" ] || MISSING_FILES+=("full_dump.sql")

if [ ${#MISSING_FILES[@]} -gt 0 ]; then
  echo "ERROR: Missing required files in backup:"
  for f in "${MISSING_FILES[@]}"; do
    echo "  - $f"
  done
  rm -rf "$RESTORE_DIR"
  exit 1
fi

echo "  ✓ Backup validated"
echo ""

# ==============================================================================
# 4. Restore Customer Configuration
# ==============================================================================
echo "============================================"
echo "  4. Restoring Customer Configuration"
echo "============================================"
echo ""

# Backup existing config if present
if [ -f "$CONFIG_FILE" ]; then
  mv "$CONFIG_FILE" "${CONFIG_FILE}.bak.$(date +%s)"
  echo "  - Existing customer-config.sh backed up"
fi

cp "$BACKUP_CONTENT/config/customer-config.sh" "$CONFIG_FILE"
chmod 600 "$CONFIG_FILE"  # holds the WG private key and generated passwords
echo "  ✓ customer-config.sh restored"

# Custom NTP servers, if the source deployment had any. Restored before the stack
# comes up: several services (S/MIME and TLS validation, KERI event timestamps,
# Keycloak token windows) misbehave in confusing ways under clock skew. World-readable
# on purpose -- chronyd re-reads it after dropping privileges to the chrony user.
if [ -f "$BACKUP_CONTENT/config/ntp.sources" ]; then
  # No mkdir: init_data_layout ran near the top of this script and creates CHRONY_DIR.
  cp "$BACKUP_CONTENT/config/ntp.sources" "$CHRONY_SOURCES_FILE"
  chmod 644 "$CHRONY_SOURCES_FILE"
  # Non-fatal: a restore onto a host without chrony, or with chronyd not yet up, must
  # not abort the restore -- the sources are picked up at the next chronyd start anyway.
  if chronyc reload sources >/dev/null 2>&1; then
    echo "  ✓ ntp.sources restored and reloaded"
  else
    echo "  ✓ ntp.sources restored (applies at next chronyd start)"
  fi
fi

# Source the restored config
source "$CONFIG_FILE"

echo ""
echo "  Customer: ${CUSTOMER_NAME:-unknown}"
echo "  Deployment: ${DEPLOYMENT_NAME:-unknown}"
echo ""

if [ "$CONFIG_ONLY" -eq 1 ]; then
  echo "============================================"
  echo "  Configuration Restore Complete"
  echo "============================================"
  echo ""
  echo "  Restored: $CONFIG_FILE"
  echo "  A copy that was already there is kept as ${CONFIG_FILE}.bak.<timestamp>."
  echo ""
  if [ -f "$SECRETS_DIR/vault-keys.json" ]; then
    echo "  NOTE: an installation is still present on this machine. The installer skips an"
    echo "        installed machine, and purge.sh deletes $CONFIG_FILE with everything else."
    echo "        The order is: backup --config-only, purge.sh, restore --config-only, install."
  else
    echo "  Next:"
    echo "  1. Edit $CONFIG_FILE, e.g. set SERVER_STATIC_IP to the address clients use."
    case "$PROJECT_DIR" in
      /usr/*)
        echo "  2. Reboot. The installer runs at boot with this configuration, and the"
        echo "     reboot also reloads the locally built images purge.sh removed."
        ;;
      *)
        echo "  2. Run: $SCRIPT_DIR/install.sh"
        ;;
    esac
  fi
  echo ""
  exit 0
fi

# ==============================================================================
# 5. Restore Secrets (Vault keys, CSR, certificates)
# ==============================================================================
echo "============================================"
echo "  5. Restoring Secrets"
echo "============================================"
echo ""

mkdir -p "$SECRETS_DIR"

# Restore vault keys
if [ -f "$BACKUP_CONTENT/secrets/vault-keys.json" ]; then
  cp "$BACKUP_CONTENT/secrets/vault-keys.json" "$SECRETS_DIR/"
  echo "  ✓ vault-keys.json restored"
else
  echo "  ✗ WARNING: vault-keys.json not in backup"
  echo "    Vault will need to be reinitialized!"
fi

# Restore CSR
if [ -f "$BACKUP_CONTENT/secrets/signing-key.csr" ]; then
  cp "$BACKUP_CONTENT/secrets/signing-key.csr" "$SECRETS_DIR/"
  echo "  ✓ signing-key.csr restored"
fi

# Restore certificates
CERT_COUNT=0
for cert in "$BACKUP_CONTENT/secrets"/*.crt "$BACKUP_CONTENT/secrets"/*.pem "$BACKUP_CONTENT/secrets"/*.cer; do
  if [ -f "$cert" ]; then
    cp "$cert" "$SECRETS_DIR/"
    echo "  ✓ $(basename "$cert") restored"
    ((CERT_COUNT++)) || true
  fi
done

# Restore TLS certificates (Caddy)
if [ -d "$BACKUP_CONTENT/config/caddy-ssl" ] && [ "$(ls -A "$BACKUP_CONTENT/config/caddy-ssl" 2>/dev/null)" ]; then
  mkdir -p "$TLS_DIR"
  cp "$BACKUP_CONTENT/config/caddy-ssl"/* "$TLS_DIR/"
  chmod 600 "$TLS_DIR"/*.key 2>/dev/null || true
  echo "  ✓ TLS certificates (Caddy) restored"
else
  echo "  - No TLS certificates in backup (will need to regenerate)"
fi

echo ""

# ==============================================================================
# 6. Generate Environment File
# ==============================================================================
echo "============================================"
echo "  6. Generating Environment File"
echo "============================================"
echo ""

# Set defaults for optional fields (same as install.sh)
POSTGRES_USER="${POSTGRES_USER:-postgres}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-postgres}"
S3_ACCESS_KEY="${S3_ACCESS_KEY:-minioadmin}"
S3_SECRET_KEY="${S3_SECRET_KEY:-minioadmin}"
S3_BUCKET_NAME="${S3_BUCKET_NAME:-stargate-bucket}"

# Image versions are pinned in docker-compose.yml (not env-driven), so the
# restored .env carries no *_VERSION entries.

LOKI_URL="${LOKI_URL:-}"

# Keycloak / APISIX / Dashboard
KEYCLOAK_ADMIN_USER="${KEYCLOAK_ADMIN_USER:-admin}"
KEYCLOAK_ADMIN_PASSWORD="${KEYCLOAK_ADMIN_PASSWORD:-}"
KEYCLOAK_APISIX_CLIENT_SECRET="${KEYCLOAK_APISIX_CLIENT_SECRET:-}"
KEYCLOAK_DASHBOARD_CLIENT_SECRET="${KEYCLOAK_DASHBOARD_CLIENT_SECRET:-}"
KEYCLOAK_SYNC_CLIENT_SECRET="${KEYCLOAK_SYNC_CLIENT_SECRET:-}"
# IP-derived public URLs (and WG_LOCAL_IP below) live only in .env -- they are
# empty in customer-config.sh and derived at install time. Restore must
# re-derive them from SERVER_STATIC_IP, or Keycloak/dashboard/mxengine fall back
# to localhost. Mirror install.sh: use the configured IP, else auto-detect.
SERVER_STATIC_IP="${SERVER_STATIC_IP:-}"
if [ -z "$SERVER_STATIC_IP" ]; then
  SERVER_STATIC_IP=$(ip -4 route get 1.1.1.1 2>/dev/null \
    | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)
fi
KEYCLOAK_PUBLIC_URL="${KEYCLOAK_PUBLIC_URL:-https://${SERVER_STATIC_IP}:8180}"
DASHBOARD_PUBLIC_URL="${DASHBOARD_PUBLIC_URL:-https://${SERVER_STATIC_IP}}"
MXENGINE_PUBLIC_ADDRESS="${MXENGINE_PUBLIC_ADDRESS:-http://localhost:8084}"
DASHBOARD_SHOW_DEV_PAGES="${DASHBOARD_SHOW_DEV_PAGES:-false}"
DASHBOARD_ROOT_URL="${DASHBOARD_ROOT_URL:-}"
DASHBOARD_ROOT_DOMAIN="${DASHBOARD_ROOT_DOMAIN:-}"
DEPLOYMENT_NAME="${DEPLOYMENT_NAME:-stargate}"

# WireGuard local configuration
WG_LOCAL_IP="${WG_LOCAL_IP:-$SERVER_STATIC_IP}"
WG_INTERFACE_PORT="${WG_INTERFACE_PORT:-19818}"
WG_PRIVATE_KEY="${WG_PRIVATE_KEY:-}"

# Preserve the auto-generated credentials from the backed-up .env. They live
# only in .env (not customer-config.sh), so they must come from the backup to
# match the restored data volumes. Read them with read_env_var rather than
# `source`-ing the .env: a Compose .env may hold unquoted values (e.g. a
# CUSTOMER_NAME with a space) that `source` would execute as commands and
# abort the restore under `set -eo pipefail`.
BACKUP_ENV="$BACKUP_CONTENT/config/.env"
if [ -f "$BACKUP_ENV" ]; then
  for _k in POSTGRES_USER POSTGRES_PASSWORD S3_ACCESS_KEY S3_SECRET_KEY \
            STALWART_ADMIN_PASSWORD MTACONF_SVC_PASSWORD KEYCLOAK_ADMIN_PASSWORD \
            KEYCLOAK_APISIX_CLIENT_SECRET KEYCLOAK_DASHBOARD_CLIENT_SECRET \
            KEYCLOAK_SYNC_CLIENT_SECRET; do
    _v=$(read_env_var "$_k" "$BACKUP_ENV")
    if [ -n "$_v" ]; then printf -v "$_k" '%s' "$_v"; fi
  done
  # Backward compat: old backups stored credentials as MINIO_ROOT_USER/PASSWORD
  if [ -z "$S3_ACCESS_KEY" ] || [ "$S3_ACCESS_KEY" = "minioadmin" ]; then
    _v=$(read_env_var MINIO_ROOT_USER "$BACKUP_ENV")
    if [ -n "$_v" ]; then S3_ACCESS_KEY="$_v"; fi
  fi
  if [ -z "$S3_SECRET_KEY" ] || [ "$S3_SECRET_KEY" = "minioadmin" ]; then
    _v=$(read_env_var MINIO_ROOT_PASSWORD "$BACKUP_ENV")
    if [ -n "$_v" ]; then S3_SECRET_KEY="$_v"; fi
  fi
  echo "  ✓ Loaded credentials from backup .env"
fi

cat > "$ENV_FILE" << EOF
# ==============================================================================
# Stargate Environment Configuration
# ==============================================================================
# Restored from backup on $(date)
# Customer: $CUSTOMER_NAME
# Deployment: $DEPLOYMENT_NAME
# ==============================================================================

# PostgreSQL
POSTGRES_USER=$POSTGRES_USER
POSTGRES_PASSWORD=$POSTGRES_PASSWORD

# Vault: per-service tokens are appended after vault-init runs.

# S3 (SeaweedFS)
S3_ACCESS_KEY=$S3_ACCESS_KEY
S3_SECRET_KEY=$S3_SECRET_KEY
S3_BUCKET_NAME=$S3_BUCKET_NAME

# Deployment
CUSTOMER_NAME=$CUSTOMER_NAME
DEPLOYMENT_NAME=$DEPLOYMENT_NAME

# KERI topology for idagent, carried over verbatim from the restored customer-config.sh.
# These MUST be written even when empty. docker-compose.yml reads them as
# \${KERI_WITNESSES:-<HIN pool>}, so omitting the keys is not neutral -- it silently
# hands a restored deployment the default witness pool at threshold 2. For a site that
# was deliberately local-only that is wrong and unrecoverable in place: its AID is
# already incepted without witnesses, and inception parameters cannot be changed
# without a KERI rotation. An empty value restores the compose default on purpose;
# a '[]' restores local-only. Both are meaningful and both must survive a restore.
KERI_WITNESSES='${KERI_WITNESSES:-}'
KERI_WITNESS_THRESHOLD="${KERI_WITNESS_THRESHOLD:-}"
KERI_WATCHER_OOBI='${KERI_WATCHER_OOBI:-}'

# Stalwart MTA
STALWART_ADMIN_PASSWORD=$STALWART_ADMIN_PASSWORD
MTACONF_SVC_PASSWORD=$MTACONF_SVC_PASSWORD

# Mail Outbound Path
SERVER_STATIC_IP=$SERVER_STATIC_IP
MXENGINE_PUBLIC_ADDRESS=$MXENGINE_PUBLIC_ADDRESS
OUTBOUND_SEALER_MX_DOMAIN=$OUTBOUND_SEALER_MX_DOMAIN
CERT_CA_IRISAGENT_DOMAIN=$CERT_CA_IRISAGENT_DOMAIN
OUTBOUND_SMTP_HOST=$OUTBOUND_SMTP_HOST
OUTBOUND_SMTP_PORT=$OUTBOUND_SMTP_PORT

# Logging
LOKI_URL=$LOKI_URL
ALLOY_HOSTNAME=$DEPLOYMENT_NAME

# Keycloak / APISIX / Dashboard
KEYCLOAK_ADMIN_USER=$KEYCLOAK_ADMIN_USER
KEYCLOAK_ADMIN_PASSWORD=$KEYCLOAK_ADMIN_PASSWORD
KEYCLOAK_APISIX_CLIENT_SECRET=$KEYCLOAK_APISIX_CLIENT_SECRET
KEYCLOAK_DASHBOARD_CLIENT_SECRET=$KEYCLOAK_DASHBOARD_CLIENT_SECRET
KEYCLOAK_SYNC_CLIENT_SECRET=$KEYCLOAK_SYNC_CLIENT_SECRET
KEYCLOAK_PUBLIC_URL=$KEYCLOAK_PUBLIC_URL
DASHBOARD_PUBLIC_URL=$DASHBOARD_PUBLIC_URL
DASHBOARD_SHOW_DEV_PAGES=$DASHBOARD_SHOW_DEV_PAGES
DASHBOARD_ROOT_URL=$DASHBOARD_ROOT_URL
DASHBOARD_ROOT_DOMAIN=$DASHBOARD_ROOT_DOMAIN

# Policy Sync
POLICY_SYNC_REPO_URL=${POLICY_SYNC_REPO_URL:-}
POLICY_SYNC_REPO_USER=${POLICY_SYNC_REPO_USER:-}
POLICY_SYNC_REPO_PASS=${POLICY_SYNC_REPO_PASS:-}
POLICY_SYNC_REPO_BRANCH=${POLICY_SYNC_REPO_BRANCH:-}
POLICY_SYNC_REPO_FOLDER=${POLICY_SYNC_REPO_FOLDER:-}
POLICY_SYNC_INTERVAL=${POLICY_SYNC_INTERVAL:-1h}

# WireGuard Local Configuration
WG_LOCAL_IP=$WG_LOCAL_IP
WG_INTERFACE_PORT=$WG_INTERFACE_PORT
WG_TRANSPORT_MODE=${WG_TRANSPORT_MODE:-tcp}
WG_PRIVATE_KEY=${WG_PRIVATE_KEY:-}
EOF
chmod 600 "$ENV_FILE"  # holds all secrets

echo "  ✓ Environment file generated"
echo ""

reset_stateful_storage
echo ""

# ==============================================================================
# 7. Start Infrastructure Services
# ==============================================================================
echo "============================================"
echo "  7. Starting Infrastructure Services"
echo "============================================"
echo ""

# As in start.sh: recreate every container; `tools` is only parked, best-effort.
STACK_PROFS=()
ALL_PROFS="$(compose config --profiles)"
for p in $(grep -vx tools <<<"$ALL_PROFS" || true); do STACK_PROFS+=(--profile "$p"); done
compose "${STACK_PROFS[@]}" up --no-start --force-recreate
compose --profile tools up --no-start stalwart-migrate >/dev/null 2>&1 || true

echo "Starting PostgreSQL, Vault, SeaweedFS..."
compose up -d postgres vault seaweedfs

echo "Waiting for PostgreSQL to be ready..."
# Probe over TCP (-h 127.0.0.1), NOT the Unix socket. On a fresh data volume the
# postgres image first runs a temporary socket-only server to execute the init
# scripts, then shuts it down and starts the real server on TCP. A socket
# pg_isready answers "ready" during that init phase, so the restore would race
# the init -> real-server restart. Waiting for TCP avoids that race.
pg_ready=false
for i in {1..60}; do
  if docker exec stargate-postgres pg_isready -h 127.0.0.1 -U "$POSTGRES_USER" > /dev/null 2>&1; then
    echo "  ✓ PostgreSQL is ready"
    pg_ready=true
    break
  fi
  echo "  Waiting... ($i/60)"
  sleep 2
done

if [ "$pg_ready" != true ]; then
  echo "ERROR: PostgreSQL did not become ready (TCP) in time"
  exit 1
fi
echo ""

# ==============================================================================
# 8. Restore Database
# ==============================================================================
echo "============================================"
echo "  8. Restoring Database"
echo "============================================"
echo ""

echo "Restoring full database dump..."
# Capture psql's real exit status (a dropped connection -> non-zero) rather than
# masking it behind the noise filter, so a mid-restore failure (server restart /
# OOM) is reported here instead of as cryptic "database is starting up" errors
# in the verify step below. No ON_ERROR_STOP: pg_dumpall's CREATE DATABASE lines
# harmlessly conflict with the init-script databases ("already exists").
# Log inside RESTORE_DIR (mode 700, removed by the EXIT trap) rather than a
# fixed /tmp path any local user could pre-create as a symlink for root to
# write through.
PSQL_LOG="$RESTORE_DIR/psql-restore.log"
if docker exec -i stargate-postgres psql -U "$POSTGRES_USER" -d postgres \
     < "$BACKUP_CONTENT/database/full_dump.sql" > "$PSQL_LOG" 2>&1; then
  grep -vE 'already exists|^CREATE' "$PSQL_LOG" | head -20 || true
  echo "  ✓ Database restore completed"
else
  echo "  ✗ ERROR: PostgreSQL restore failed -- the server likely restarted or"
  echo "    ran out of memory mid-restore. Last lines of output:"
  tail -20 "$PSQL_LOG"
  exit 1
fi
echo ""

# Verify databases exist
echo "Verifying databases..."
MISSING_DBS=0
# Listed once: `grep -q` on the live pipeline can SIGPIPE psql, and pipefail then reports a present database as missing.
DB_NAMES="$(docker exec stargate-postgres psql -U "$POSTGRES_USER" -lqt | cut -d \| -f 1)" || DB_NAMES=""
for DB in smimekeys_client policy irisagent mxengine dashboard keycloak; do
  if grep -qw "$DB" <<<"$DB_NAMES"; then
    echo "  ✓ $DB exists"
  else
    echo "  ✗ $DB missing"
    MISSING_DBS=$((MISSING_DBS + 1))
  fi
done
# Stalwart: `stalwart` (0.16) and/or `stalwart_v1` (1.x). Count tables, not databases: the
# init SQL creates both empty. A missing database counts as 0; a failed query stops the restore.
db_table_count() {
  local exists
  exists="$(docker exec stargate-postgres psql -U "$POSTGRES_USER" -v ON_ERROR_STOP=1 -d postgres -tAc \
    "SELECT count(*) FROM pg_database WHERE datname='$1'")" || return 1
  if [ "$exists" != 1 ]; then echo 0; return 0; fi
  docker exec stargate-postgres psql -U "$POSTGRES_USER" -v ON_ERROR_STOP=1 -d "$1" -tAc \
    "SELECT count(*) FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace WHERE c.relkind='r' AND s.nspname='public'"
}
if ! STALWART_016_TABLES="$(db_table_count stalwart)" || ! STALWART_V1_TABLES="$(db_table_count stalwart_v1)"; then
  echo "ERROR: cannot count the tables of the Stalwart databases; see the psql error above." >&2
  exit 1
fi
STALWART_STORES=""
if [ "$STALWART_016_TABLES" -gt 0 ]; then STALWART_STORES="stalwart (0.16 store, $STALWART_016_TABLES tables)"; fi
if [ "$STALWART_V1_TABLES" -gt 0 ]; then STALWART_STORES="${STALWART_STORES:+$STALWART_STORES, }stalwart_v1 (1.x store, $STALWART_V1_TABLES tables)"; fi
if [ -n "$STALWART_STORES" ]; then
  echo "  ✓ $STALWART_STORES"
else
  echo "  ✗ no Stalwart store restored (stalwart and stalwart_v1 are both empty)"
  MISSING_DBS=$((MISSING_DBS + 1))
fi
# The full-dump restore pipes through `head`, so its exit status can't be
# trusted; treat a missing expected DB as a hard restore failure instead of
# printing a green checkmark over lost data.
if [ "$MISSING_DBS" -gt 0 ]; then
  echo ""
  echo "ERROR: $MISSING_DBS expected database(s) missing after restore — the full dump did not apply cleanly."
  echo "  Inspect the restore output above and $BACKUP_CONTENT/database/full_dump.sql"
  exit 1
fi

# Which Stalwart store is live? With backup.sh's migration record, restore it; without it but
# with both stores populated, the backup was taken on 0.16 after a rollback: the 1.x copy is stale.
STALWART_MIGRATED_RECORD="$BACKUP_CONTENT/database/stalwart-migrated"
if [ -f "$STALWART_MIGRATED_RECORD" ] && [ "$STALWART_V1_TABLES" -eq 0 ]; then
  echo ""
  echo "ERROR: this backup was taken after the Stalwart 1.x cutover, but stalwart_v1 is empty"
  echo "  after the restore -- the full dump did not apply cleanly."
  echo "  Inspect the restore output above and $BACKUP_CONTENT/database/full_dump.sql"
  exit 1
elif [ -f "$STALWART_MIGRATED_RECORD" ]; then
  echo "  Restoring the Stalwart migration record (stalwart_v1 is the live store)..."
  mkdir -p "$DATA_DIR/stalwart-migrate" && chmod 700 "$DATA_DIR/stalwart-migrate"
  install -m 600 "$STALWART_MIGRATED_RECORD" "$DATA_DIR/stalwart-migrate/migrated"
elif [ "$STALWART_V1_TABLES" -gt 0 ] && [ "$STALWART_016_TABLES" -gt 0 ]; then
  # An earlier set-aside store may hold older 1.x mail: keep it and use a new name instead.
  ASIDE_DB=stalwart_v1_superseded
  SUP_COUNT="$(docker exec stargate-postgres psql -U "$POSTGRES_USER" -d postgres -tAc \
    "SELECT count(*) FROM pg_database WHERE datname = 'stalwart_v1_superseded'")" || SUP_COUNT=""
  case "$SUP_COUNT" in
    0) ;;
    1) ASIDE_DB="stalwart_v1_superseded_$(date +%Y%m%d%H%M%S)" ;;
    *) echo "ERROR: cannot list the Stalwart databases (psql error above); run restore.sh again." >&2; exit 1 ;;
  esac
  echo "  No migration record in this backup: the 0.16 store was live when it was taken."
  echo "  Setting the stale stalwart_v1 copy aside as $ASIDE_DB (it may hold mail"
  echo "  received under 1.x before the rollback); the 0.16 store is migrated on start."
  if [ "$ASIDE_DB" != stalwart_v1_superseded ]; then
    echo "  stalwart_v1_superseded from an earlier cycle is kept too. Once neither is needed:"
    echo "  docker exec stargate-postgres dropdb -U $POSTGRES_USER <name>"
  fi
  # Terminate stray sessions first: RENAME fails on a busy database.
  docker exec stargate-postgres psql -U "$POSTGRES_USER" -v ON_ERROR_STOP=1 -d postgres -qc \
    "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'stalwart_v1'" -qc \
    "ALTER DATABASE stalwart_v1 RENAME TO $ASIDE_DB" \
    || { echo "ERROR: could not set stalwart_v1 aside as $ASIDE_DB (psql error above);" >&2
         echo "  the restore stopped after the databases: Vault and the stack start did not run." >&2
         echo "  Fix the cause and run restore.sh again with the same archive." >&2
         exit 1; }
fi
echo ""

# ==============================================================================
# 9. Handle Vault (initialize fresh or unseal existing, then restore secrets)
# ==============================================================================
echo "============================================"
echo "  9. Setting up Vault"
echo "============================================"
echo ""

# vault-init is idempotent: it initializes a fresh Vault, or unseals an existing
# one using the restored vault-keys.json. Running it unconditionally keeps all
# init/unseal logic in one place (init-vault.sh, reached over the docker network
# -- Vault's 8200 port is not published to the host) and ensures the token sync
# and secret restore below run on every path, not only on a fresh install.
#
# Detached + `docker wait` captures the init container's exit code; compose's
# `depends_on: vault (service_healthy)` makes vault-init wait for Vault first.
echo "Initializing / unsealing Vault via vault-init..."
VAULT_ALLOW_REINIT=true compose up -d vault-init

VAULT_INIT_EXIT=$(docker wait stargate-vault-init 2>/dev/null) || VAULT_INIT_EXIT=1
if [ "$VAULT_INIT_EXIT" != "0" ]; then
  echo "  ✗ vault-init exited with code $VAULT_INIT_EXIT"
  echo "    Check logs: docker compose logs vault-init"
  exit 1
fi

if [ ! -f "$SECRETS_DIR/vault-keys.json" ]; then
  echo "  ✗ ERROR: vault-keys.json not found after vault-init"
  exit 1
fi

echo "  ✓ Vault ready"

# Sync before any service starts.
if ! sync_service_tokens_to_env; then
  echo "  ✗ ERROR: could not sync per-service Vault tokens"
  exit 1
fi
purge_root_token_from_config

VAULT_TOKEN=$(service_token VAULT_TOKEN_RESTORE 2>/dev/null || echo "")
export VAULT_TOKEN
if [ -z "$VAULT_TOKEN" ]; then
  echo "  ✗ ERROR: no restore token available; cannot restore Vault secrets"
  exit 1
fi

VAULT_RESTORE_INCOMPLETE=false
VAULT_IN_ARCHIVE=false

# -----------------------------------------------------------------
# Restore Vault KV secrets from backup (runs on every path)
# -----------------------------------------------------------------
if [ -d "$BACKUP_CONTENT/vault" ]; then
  echo ""
  echo "  Restoring Vault secrets from backup..."
  VAULT_IN_ARCHIVE=true
  RESTORED_SECRETS=0
  VAULT_RESTORE_FAILED=0
  for mount_dir in "$BACKUP_CONTENT/vault"/*/; do
    [ -d "$mount_dir" ] || continue
    mount_name=$(basename "$mount_dir")
    echo "    Restoring: $mount_name..."
    vault_kv_restore_mount_dir "$mount_dir"
  done
  ARCHIVED_SECRETS=$(jq -r '.contents.vault_secrets // empty' "$BACKUP_CONTENT/manifest.json" 2>/dev/null || true)
  echo ""
  if [ "$VAULT_RESTORE_FAILED" -gt 0 ]; then
    echo "  ✗ ERROR: $VAULT_RESTORE_FAILED Vault secret(s) could not be restored (see above)"
    VAULT_RESTORE_INCOMPLETE=true
  fi
  if [ -n "$ARCHIVED_SECRETS" ] && [ "$RESTORED_SECRETS" -ne "$ARCHIVED_SECRETS" ]; then
    echo "  ✗ ERROR: the archive lists $ARCHIVED_SECRETS Vault secret(s), $RESTORED_SECRETS were restored"
    VAULT_RESTORE_INCOMPLETE=true
  fi
  echo "  $([ "$VAULT_RESTORE_INCOMPLETE" = true ] && echo "✗" || echo "✓") $RESTORED_SECRETS Vault secret(s) restored"
else
  echo ""
  echo "  ⚠ No Vault secrets in backup (older backup format)"
  echo "    S/MIME keys and other secrets will need to be regenerated"
fi
echo ""

# ==============================================================================
# 9b. Restore MinIO objects (message archives, irisagent objects)
# ==============================================================================
echo "============================================"
echo "  Restoring S3 objects"
echo "============================================"
echo ""

AWS_CLI_IMAGE="$(compose_service_image seaweedfs-init)"
# Support both new (s3/) and legacy (minio/) backup directory layouts
if [ -d "$BACKUP_CONTENT/s3/${S3_BUCKET_NAME}" ]; then
  S3_BACKUP_DIR="$BACKUP_CONTENT/s3"
elif [ -d "$BACKUP_CONTENT/minio/${S3_BUCKET_NAME}" ]; then
  S3_BACKUP_DIR="$BACKUP_CONTENT/minio"
else
  S3_BACKUP_DIR=""
fi

if [ -n "$S3_BACKUP_DIR" ] && [ -z "$AWS_CLI_IMAGE" ]; then
  echo "  ✗ WARNING: no aws-cli image found in compose (seaweedfs-init); S3 objects not restored"
elif [ -n "$S3_BACKUP_DIR" ]; then
  # Sync objects back via a throwaway aws-cli container sharing seaweedfs's
  # network namespace. The bucket is created by seaweedfs-init beforehand.
  compose up -d seaweedfs-init > /dev/null 2>&1 || true
  docker wait stargate-seaweedfs-init > /dev/null 2>&1 || true
  if docker run --rm --network "container:stargate-seaweedfs" \
      -e "AWS_ACCESS_KEY_ID=${S3_ACCESS_KEY}" \
      -e "AWS_SECRET_ACCESS_KEY=${S3_SECRET_KEY}" \
      -e "AWS_DEFAULT_REGION=us-east-1" \
      -v "$S3_BACKUP_DIR:/backup" \
      "$AWS_CLI_IMAGE" s3 sync --quiet \
      --endpoint-url http://127.0.0.1:8333 \
      "/backup/${S3_BUCKET_NAME}" "s3://${S3_BUCKET_NAME}"; then
    echo "  ✓ S3 objects restored"
  else
    echo "  ✗ WARNING: S3 restore failed (archived objects may be missing)"
  fi
else
  echo "  - No S3 objects in backup; skipping"
fi
echo ""

# ==============================================================================
# 10. Start Application Services
# ==============================================================================
echo "============================================"
echo "  10. Starting Application Services"
echo "============================================"
echo ""

# Install and enable the systemd unit, then start the stack through it
# (`enable --now` runs start.sh). This both brings everything up now and makes
# the stack auto-start on boot, so the post-restore state matches the boot
# state instead of relying on a one-off `docker compose up -d`.
setup_systemd_service

echo ""
echo "Waiting for services to initialize..."
sleep 10

# ==============================================================================
# 11. Verify Services
# ==============================================================================
echo "============================================"
echo "  11. Verifying Services"
echo "============================================"
echo ""

compose ps

echo ""

# Check service health
# Probed via APISIX so these checks do not depend on the per-service host ports.
SERVICES=("smimekeys-client:smimekeys" "policy:policy" "irisagent:irisagent" "mxengine:mxengine")
echo "Service health checks:"
for svc in "${SERVICES[@]}"; do
  NAME="${svc%%:*}"
  ROUTE="${svc##*:}"
  if curl -sf "http://localhost:9080/$ROUTE/liveness" > /dev/null 2>&1; then
    echo "  ✓ $NAME is healthy"
  else
    echo "  - $NAME not responding (may still be starting)"
  fi
done
echo ""

# ==============================================================================
# Cleanup
# ==============================================================================
rm -rf "$RESTORE_DIR"

# ==============================================================================
# Summary
# ==============================================================================
echo ""
echo "============================================"
echo "  Restore Complete!"
echo "============================================"
echo ""
echo "  Customer: $CUSTOMER_NAME"
echo "  Deployment: $DEPLOYMENT_NAME"
echo ""
echo "  What was restored:"
echo "  ------------------"
echo "  ✓ Customer configuration"
echo "  ✓ Database (all tables and data)"
echo "  ✓ Vault keys"
if [ "$VAULT_IN_ARCHIVE" = true ]; then
  if [ "$VAULT_RESTORE_INCOMPLETE" = true ]; then
    echo "  ✗ Vault secrets: INCOMPLETE, $RESTORED_SECRETS restored"
  else
    echo "  ✓ Vault secrets: $RESTORED_SECRETS (S/MIME keys, DKIM/ARC and TLS keys, WG key, ...)"
  fi
fi
if [ $CERT_COUNT -gt 0 ]; then
  echo "  ✓ S/MIME certificates ($CERT_COUNT files)"
fi
if [ -n "$WG_PRIVATE_KEY" ]; then
  echo "  ✓ WireGuard private key"
fi
echo ""
echo "  Service URLs:"
echo "  -------------"
echo "  smimekeys-client:  http://localhost:8081"
echo "  policy:            http://localhost:8082"
echo "  irisagent:         http://localhost:8083"
echo "  mxengine:          http://localhost:8084"
echo ""
echo "  Service management:"
echo "  -------------------"
echo "  The 'stargate' systemd unit is enabled (auto-starts on boot)."
echo "  systemctl {start|stop|status|restart} stargate"
echo "  ./scripts/start.sh  |  ./scripts/stop.sh"
echo ""
echo "  If services show errors, wait a minute and check:"
echo "    docker compose logs -f <service-name>"
echo ""

enable_greenboot

# Move a consumed archive out of the drop zone so a re-run or a future
# first-boot check won't re-trigger on it. Best-effort: this cleanup must
# never flip an already-successful restore's exit code to non-zero (dashboard
# / bootc first-boot automation reads restore.sh's exit status).
if [ "${BACKUP_FILE#"$DATA_DIR/restore/"}" != "$BACKUP_FILE" ]; then
  if mkdir -p "$DATA_DIR/restore/restored" 2>/dev/null \
     && mv -f "$BACKUP_FILE" "$DATA_DIR/restore/restored/" 2>/dev/null; then
    echo "  Archive moved to $DATA_DIR/restore/restored/ (won't re-trigger)."
  else
    echo "  NOTE: could not move consumed archive out of the drop zone (restore still succeeded)."
  fi
fi

if [ "$VAULT_RESTORE_INCOMPLETE" = true ]; then
  echo "" >&2
  echo "ERROR: the Vault secrets were restored INCOMPLETELY (see above)." >&2
  echo "  Mail signing, TLS or S/MIME may fail until the missing secrets are re-created." >&2
  exit 3
fi
exit 0
