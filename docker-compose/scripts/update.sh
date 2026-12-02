#!/bin/bash
set -eo pipefail

# ==============================================================================
# Stargate Update Script
# ==============================================================================
# Re-reads customer-config.sh, regenerates .env, and restarts all services.
# Can also jump the deployment repo itself to a specific tested release.
#
# Use cases:
#   - Update mail domains, WireGuard config, or any other customer settings
#   - Change passwords or credentials
#   - Jump straight to a released version, including installs several
#     versions behind: --release <tag> (image versions are pinned in that
#     release's docker-compose.yml, not in this config)
#
# Usage:
#   ./scripts/update.sh                    # regenerate .env and restart
#   ./scripts/update.sh --env-only         # regenerate .env without restarting
#   ./scripts/update.sh --list-releases    # show available release tags
#   ./scripts/update.sh --release <tag> [--skip-backup]
#                                          # update the deployment repo to
#                                          # <tag> (whose docker-compose.yml
#                                          # carries the pinned image versions;
#                                          # a backup is taken first unless
#                                          # --skip-backup is given), then run
#                                          # the normal update flow below
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
. "$SCRIPT_DIR/lib/paths.sh"

# Mirror this run's stdout+stderr into $UPDATE_LOG (in addition to the
# terminal), so a failed update is diagnosable from the log file alone --
# picked up by send-logs-to-support.sh -- without needing to have been
# watched live. Guarded so this is a no-op on the internal re-exec that
# --release performs after checking out the target tag (below): that
# re-exec'd process inherits the already-redirected stdout/stderr rather than
# attaching a second tee on top.
if [ -z "${STARGATE_UPDATE_LOG_ACTIVE:-}" ]; then
  export STARGATE_UPDATE_LOG_ACTIVE=1
  exec > >(tee -a "$UPDATE_LOG") 2>&1
fi

echo "$(date -Iseconds) update.sh invoked: $0 $*"

# Source install.sh for shared functions (load_customer_config, generate_env_file, etc.)
STARGATE_SOURCE_ONLY=1 source "$SCRIPT_DIR/install.sh"
. "$SCRIPT_DIR/lib/env.sh"
. "$SCRIPT_DIR/lib/config-sync.sh"
. "$SCRIPT_DIR/lib/manifest.sh"
. "$SCRIPT_DIR/lib/keycloak-sync.sh"
. "$SCRIPT_DIR/lib/network.sh"

# Parse arguments. ENV_ONLY defaults from STARGATE_UPDATE_ENV_ONLY so that
# `--release <tag> --env-only` survives the flag-less re-exec below: without
# this, the re-exec'd process would always fall through to a full restart,
# silently ignoring --env-only rather than doing what was actually asked
# (stage the release's config/versions without restarting yet).
ENV_ONLY="${STARGATE_UPDATE_ENV_ONLY:-false}"
SKIP_BACKUP=false
RELEASE_TAG=""
LIST_RELEASES=false
while [ "$#" -gt 0 ]; do
  case "$1" in
    --env-only)
      ENV_ONLY=true
      shift
      ;;
    --skip-backup)
      SKIP_BACKUP=true
      shift
      ;;
    --release)
      RELEASE_TAG="${2:-}"
      if [ -z "$RELEASE_TAG" ]; then
        echo "ERROR: --release requires a tag argument, e.g. --release v0.5.3"
        exit 1
      fi
      shift 2
      ;;
    --list-releases)
      LIST_RELEASES=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--env-only] [--release <tag> [--skip-backup]] [--list-releases]"
      echo ""
      echo "  --env-only        Regenerate .env without restarting services"
      echo "  --release <tag>   Update the deployment repo to <tag> and apply that"
      echo "                    release's tested app versions, then run the normal"
      echo "                    update flow. Takes a backup first unless"
      echo "                    --skip-backup is given."
      echo "  --skip-backup     Skip the pre-update backup (only with --release)"
      echo "  --list-releases   List available release tags"
      echo ""
      echo "With no flags: edit customer-config.sh first, then run this script to"
      echo "apply changes."
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      echo "Usage: $0 [--env-only] [--release <tag>] [--list-releases]"
      exit 1
      ;;
  esac
done

cd "$PROJECT_DIR"

if [ "$LIST_RELEASES" = true ]; then
  echo "Fetching available releases from origin..."
  if ! manifest_git_fetch_origin; then
    echo "ERROR: could not fetch from 'origin' -- check network/remote access."
    exit 1
  fi
  echo ""
  echo "Recent release tags (most recent first). '(manifest available)' means"
  echo "'--release <tag>' can be used today; '(no manifest yet)' means the"
  echo "release's manifest MR hasn't been merged to main yet."
  echo ""
  while read -r t; do
    [ -n "$t" ] || continue
    if manifest_exists "$t"; then
      echo "  $t  (manifest available)"
    else
      echo "  $t  (no manifest yet)"
    fi
  done < <(git tag --sort=-creatordate | head -20)
  TOTAL=$(git tag | wc -l)
  echo ""
  echo "Showing 20 most recent of $TOTAL total tags. Run 'git tag' for the full list."
  exit 0
fi

if [ -n "$RELEASE_TAG" ]; then
  echo "============================================"
  echo "  Release update: $RELEASE_TAG"
  echo "============================================"
  echo ""

  echo "=== Fetching release manifest ==="
  MANIFEST_JSON="$(manifest_fetch_json "$RELEASE_TAG")"
  echo "  Manifest found for $RELEASE_TAG."
  echo ""

  # Captured before anything is touched, purely for the backup label below.
  CURRENT_VERSION="$(detect_app_version "$PROJECT_DIR")"

  if [ "$SKIP_BACKUP" = true ]; then
    echo "=== Skipping backup (--skip-backup) ==="
  else
    echo "=== Backing up before update (this can take a few minutes) ==="
    # Exit 3: the archive exists but its Vault section is incomplete. An update
    # does not modify KV data, so the rollback point is still usable.
    BACKUP_RC=0
    "$SCRIPT_DIR/backup.sh" --label "${CURRENT_VERSION}-pre_update" || BACKUP_RC=$?
    if [ "$BACKUP_RC" -eq 3 ]; then
      echo "WARNING: pre-update backup is missing Vault secrets; continuing." >&2
    elif [ "$BACKUP_RC" -ne 0 ]; then
      echo "ERROR: pre-update backup failed (exit $BACKUP_RC); aborting." >&2
      exit "$BACKUP_RC"
    fi
  fi
  echo ""

  echo "=== Versions shipped by $RELEASE_TAG (pinned in that tag's docker-compose.yml) ==="
  manifest_show_images "$MANIFEST_JSON"
  echo ""

  echo "=== Updating deployment repo to $RELEASE_TAG ==="
  # Force past any local edits to tracked files (e.g. a hand-patched
  # docker-compose.yml) -- git is the single source of truth here, matching
  # the fix already applied to the ops-agent's own GitPull. Same
  # non-interactive guards as manifest_git_fetch_origin, so an unreachable
  # remote or a hidden prompt fails fast instead of hanging.
  if ! GIT_TERMINAL_PROMPT=0 \
       GIT_SSH_COMMAND='ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10' \
       timeout "$MANIFEST_GIT_TIMEOUT" git checkout -f "$RELEASE_TAG" </dev/null; then
    echo "ERROR: git checkout of $RELEASE_TAG failed or timed out."
    echo "Nothing has been changed -- the deployment repo is still on its previous"
    echo "revision (image versions live in the tag's docker-compose.yml, delivered by"
    echo "this checkout). Re-running '$0 --release $RELEASE_TAG' is safe and will retry."
    exit 1
  fi
  echo ""

  echo "Continuing update as release $RELEASE_TAG..."
  echo ""
  # Re-exec a FRESH copy of this script (now checked out at $RELEASE_TAG),
  # with NO flags. This is deliberate, not incidental: the checkout above just
  # rewrote this very file on disk out from under the running process, and a
  # bash script cannot safely keep executing inline once its own source file
  # has changed underneath it (the same reasoning behind the ops-agent
  # splitting GitPull from a separately-launched RunUpdateScript, rather than
  # continuing in-process after the checkout). The checkout above already brought
  # $RELEASE_TAG's docker-compose.yml (with its pinned image versions), so the
  # freshly re-exec'd plain `update.sh` does exactly the right thing with its own
  # -- possibly different -- code, whether $RELEASE_TAG is newer or older than
  # what was running a moment ago. STARGATE_UPDATE_RELEASE is
  # passed through only so the continued run's banner below can still name
  # the release; it has no effect on control flow, so this remains correct
  # even against a $RELEASE_TAG whose update.sh predates this flag entirely.
  # STARGATE_UPDATE_ENV_ONLY carries the original --env-only choice through
  # the same way, so `--release <tag> --env-only` actually stops after
  # regenerating .env instead of silently doing a full restart.
  export STARGATE_UPDATE_RELEASE="$RELEASE_TAG"
  export STARGATE_UPDATE_ENV_ONLY="$ENV_ONLY"
  export STARGATE_UPDATE_FROM="$CURRENT_VERSION"
  exec "$SCRIPT_DIR/update.sh"
fi

echo "============================================"
echo "  Stargate Configuration Update"
if [ -n "${STARGATE_UPDATE_RELEASE:-}" ]; then
  echo "  (continuing --release $STARGATE_UPDATE_RELEASE)"
fi
echo "============================================"
echo ""

# KEYS_FILE comes from the sourced install.sh.
if [ ! -f "$KEYS_FILE" ]; then
  echo "ERROR: $KEYS_FILE not found -- Vault has never been initialized here."
  echo "  Run ./scripts/install.sh."
  exit 1
fi

regenerate_env_file

if [ "$ENV_ONLY" = true ]; then
  echo "Done. .env updated (--env-only, services not restarted)."
  echo ""
  echo "To apply changes: ./scripts/start.sh (or: systemctl restart stargate)"
  exit 0
fi

# Pull new images and restart changed services. Deliberately NOT --quiet:
# Compose's own per-service progress ("Pulling mxengine ... done") is exactly
# the visibility that was missing when diagnosing past update issues -- a
# silent multi-minute block here reads as a hang. Pulling changes no running container, and
# it goes before the store check below, which can stop 0.16: mail must not wait on a download.
echo "=== Pulling images ==="
compose pull
# `pull` skips the tools profile; the migration would otherwise fetch its image inside a 300 s limit.
compose --profile tools pull stalwart-migrate >/dev/null 2>&1 || true

# The Stalwart store check runs before any recreate: if the migration refuses, only the checkout
# changed. --no-recreate: a new Postgres pin must not replace the live container here; this only
# starts Postgres if the stack was stopped.
echo ""
echo "=== Checking the Stalwart store ==="
V0_WAS_RUNNING="$(docker inspect -f '{{.State.Running}}' stargate-stalwart 2>/dev/null || true)"
compose up -d --no-recreate postgres
MIGRATE_RC=0
"$SCRIPT_DIR/stalwart-migrate.sh" auto || MIGRATE_RC=$?
if [ "$MIGRATE_RC" -ne 0 ]; then
  echo "ERROR: Stalwart store migration failed; services not recreated." >&2
  if [ "$MIGRATE_RC" -eq 4 ]; then
    echo "  Stalwart 1.x may hold mail that 0.16 lacks; do NOT go back to an older release." >&2
    echo "  Fix the cause shown above and run this script again." >&2
  elif [ "$MIGRATE_RC" -eq 5 ]; then
    echo "  Another stalwart-migrate run (e.g. the boot-time start) holds the lock. Wait until it" >&2
    echo "  ends, then run this script again; do NOT go back to an older release meanwhile." >&2
  else
    PREV_TAG="<previous tag>"
    if [ -n "${STARGATE_UPDATE_FROM:-}" ] && git rev-parse -q --verify "refs/tags/$STARGATE_UPDATE_FROM" >/dev/null; then
      PREV_TAG="$STARGATE_UPDATE_FROM"
    fi
    # The checkout is already on the new release: the next start.sh would fail the same way.
    echo "  The 0.16 store was NOT modified. Go back to the previous release now, before a" >&2
    echo "  restart or reboot takes the whole stack down: ./scripts/update.sh --release $PREV_TAG" >&2
  fi
  exit 1
fi

# The migration above may have stopped a running 0.16 for its final pass. Any exit before 1.x
# replaces it (a failed step, or a signal, which leaves $? at 0 in an EXIT trap) must not leave
# the box without a mail server. Once 1.x is up the image check below no longer matches.
restart_016_if_stopped() {
  local state
  state="$(docker inspect -f '{{.Config.Image}} {{.State.Running}}' stargate-stalwart 2>/dev/null || true)"
  if [ "$V0_WAS_RUNNING" = true ] && [[ "$state" == *:v0.*" false" ]]; then
    "$SCRIPT_DIR/stalwart-migrate.sh" restart-016 || true
  fi
}
on_exit() {
  restart_016_if_stopped
  # Once 1.x has started on a new copy it may hold mail, however this run ended.
  if [ "${SEED_ROLES:-0}" = 1 ]; then "$SCRIPT_DIR/stalwart-migrate.sh" copy-started || true; fi
}
trap on_exit EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

# vault.hcl is a bind mount, so a plain `up -d` would keep the old process.
echo ""
echo "=== Recreating Vault (picks up config/vault/vault.hcl) ==="
compose up -d --force-recreate vault

# Must precede the app services -- see lib/vault-tokens.sh. Also unseals Vault.
echo ""
echo "=== Provisioning per-service Vault tokens ==="
if ! ensure_service_tokens; then
  echo "ERROR: could not provision per-service Vault tokens; services not recreated." >&2
  exit 1
fi

echo ""
echo "=== Checking the Keycloak client sync account ==="
compose up -d postgres
if ! keycloak_sync_client_ready; then
  compose stop keycloak
  if ! ensure_keycloak_sync_client; then
    echo "WARNING: could not provision the Keycloak client $KEYCLOAK_SYNC_CLIENT_ID." >&2
    echo "  Keycloak redirect URIs will not follow address changes until this is resolved." >&2
  fi
fi

echo ""
echo "=== Recreating services ==="
# Re-seed default-role permissions only right after a copy into 1.x (see start.sh).
SEED_ROLES=0
if "$SCRIPT_DIR/stalwart-migrate.sh" seed-roles; then
  SEED_ROLES=1
  export STALWART_UPDATE_ROLE_PERMISSIONS=true
fi
if ! compose up -d --remove-orphans; then
  echo "ERROR: services failed to come up; the update is only half applied." >&2
  SW_IMAGE="$(docker inspect -f '{{.Config.Image}}' stargate-stalwart 2>/dev/null || true)"
  if [[ "$SW_IMAGE" == *:v0.* ]]; then
    # The EXIT trap (restart_016_if_stopped) restarts 0.16 if it was running before the check.
    echo "  Stalwart is still 0.16 (kept running if it was before). Fix the cause above and run this" >&2
    echo "  script again; it re-checks the store and migrates again if 0.16 has taken mail since." >&2
  fi
  exit 1
fi
if [ "$SEED_ROLES" = 1 ]; then "$SCRIPT_DIR/stalwart-migrate.sh" seed-roles-done; fi
# Captured first: `grep -q` exits at its match and SIGPIPEs compose, which pipefail reads as no match.
SERVICES="$(compose config --services 2>/dev/null || true)"
if ! grep -qx idagent <<<"$SERVICES"; then
  docker stop stargate-idagent >/dev/null 2>&1 || true
fi

docker wait stargate-stalwart-provision >/dev/null 2>&1 || true
if stalwart_restart_requested; then
  echo "Stalwart listener settings changed; restarting it so they apply..."
  compose restart stalwart || echo "WARNING: could not restart stalwart" >&2
fi

# The 0.16 relay route logins the copy could not carry (see start.sh).
"$SCRIPT_DIR/stalwart-migrate.sh" apply-relay-creds \
  || echo "WARNING: could not set the migrated relay route credentials; the next start retries." >&2

# Handle Dozzle enable/disable and credential updates
update_dozzle() {
  local dozzle_enabled
  dozzle_enabled=$(read_env_var DOZZLE_ENABLED "$CONFIG_FILE")

  local dozzle_running
  dozzle_running=$(compose --profile dozzle ps --format '{{.Name}}' 2>/dev/null | grep -q stargate-dozzle && echo "true" || echo "false")

  if [ "$dozzle_enabled" != "true" ]; then
    if [ "$dozzle_running" = "true" ]; then
      echo ""
      echo "Dozzle disabled in config - stopping..."
      compose --profile dozzle down
    fi
    return 0
  fi

  # Dozzle is enabled - authentication is handled by oauth2-proxy -> Keycloak
  # (no local users.yml). --force-recreate: see the rationale in start.sh.
  echo ""
  echo "Starting Dozzle (behind oauth2-proxy -> Keycloak)..."
  if ! compose --profile dozzle up -d --force-recreate dozzle oauth2-proxy; then
    echo "WARNING: Dozzle failed to start; continuing without it." >&2
  fi
}

update_dozzle

# A created, never started container keeps the migration tool's image from the prune below.
compose --profile tools up --no-start stalwart-migrate >/dev/null 2>&1 \
  || echo "WARNING: could not create the stalwart-migrate container; the prune may remove its image." >&2

# Clean up stale Docker resources (old images, orphaned volumes, build cache)
echo ""
echo "Cleaning up unused Docker resources..."
docker image prune -af --filter "until=24h" 2>/dev/null | tail -1 || true
docker volume prune -f 2>/dev/null | tail -1 || true
docker builder prune -af --keep-storage=1GB 2>/dev/null | tail -1 || true

echo ""
echo "============================================"
echo "  Update Complete"
echo "============================================"
echo ""
echo "  Changes applied from: $CONFIG_FILE"
echo "  Environment file:     $ENV_FILE"
if [ -n "${STARGATE_UPDATE_RELEASE:-}" ]; then
  echo "  Release:              $STARGATE_UPDATE_RELEASE"
fi
echo ""
echo "  Verify with: docker compose ps"
echo "  Full log:    $UPDATE_LOG"
echo ""
