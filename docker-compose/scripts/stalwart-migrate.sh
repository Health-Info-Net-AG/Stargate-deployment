#!/usr/bin/env bash
# Stalwart 0.16.27 -> 1.x store migration. `auto` runs from start.sh on every bring-up, before
# Stalwart, and is a no-op unless a 0.16 store is waiting. The `stalwart` database is copied,
# read-only, into `stalwart_v1`, so a `bootc rollback` lands on the untouched 0.16 store. Any
# failure exits non-zero: stargate.service fails and the first boot after a switch rolls back.
#
# Usage: stalwart-migrate.sh {auto|preflight|status|report|reset [--force]|mark-migrated [--force]|
#                            restart-016|seed-roles|seed-roles-done|copy-started|apply-relay-creds}
#   auto           what start.sh calls
#   copy-started   from start.sh/update.sh on any exit: notes when 1.x has started on a new copy
#   apply-relay-creds  once 1.x runs: set the 0.16 relay route credentials on the migrated routes
#   reset          drop an unfinished 1.x copy and the migration state so the next bring-up
#                  copies again. Refused on a migrated box, where stalwart_v1 is the LIVE store:
#                  --force sets it aside as the superseded store (or drops it if there is no
#                  room) and re-copies the 0.16 store, losing all mail received since the cutover.
#   mark-migrated  record a complete 1.x store (e.g. a restored one) as migrated, no copy
set -euo pipefail

# The tool image is declared once, as the `stalwart-migrate` service in docker-compose.yml.
COMPOSE_YML="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docker-compose.yml"
MIGRATE_IMAGE="${MIGRATE_IMAGE:-$(docker compose --profile tools -f "$COMPOSE_YML" config --images 2>/dev/null | grep -m1 '^stalwartlabs/stalwart-migrate:' || true)}"
# compose config needs docker working; fall back to the declared line so the image still
# resolves offline.
[ -n "$MIGRATE_IMAGE" ] || MIGRATE_IMAGE="$(sed -n 's#^ *image: *\(stalwartlabs/stalwart-migrate:[^ "]*\).*#\1#p' "$COMPOSE_YML" 2>/dev/null | head -n1)"
SOURCE_DB="${SOURCE_DB:-stalwart}"
TARGET_DB="${TARGET_DB:-stalwart_v1}"
SUPERSEDED_DB="${TARGET_DB}_superseded"
DATA_DIR="${STARGATE_DATA_DIR:-/var/data}"
STATE_DIR="${STATE_DIR:-$DATA_DIR/stalwart-migrate}"
CFG_DIR="$STATE_DIR/cfg"
FINAL_FP="$STATE_DIR/final-source-fingerprint"
DONE_MARKER="$STATE_DIR/migrated"                  # ours: after `verify --full`, by mark-migrated, or by restore.sh
SEED_FLAG="$STATE_DIR/seed-roles"                  # touched when a copy (re)built the 1.x store: the bring-up
                                                   # that starts it runs once with STALWART_UPDATE_ROLE_PERMISSIONS=true
UNUSED_FLAG="$STATE_DIR/copy-unused"               # touched with it; gone once 1.x has started on the copy
RELAY_FILE="$STATE_DIR/relay-creds.json"           # relay route credentials read from 0.16, until applied to 1.x
CLI_CONTAINER="${CLI_CONTAINER:-stargate-stalwart-provision}"   # its image carries /opt/stalwart-cli
CLI_BIN="${CLI_BIN:-/opt/stalwart-cli}"
MIGRATE_CONTAINER="${MIGRATE_CONTAINER:-stargate-stalwart-migrate}"
LOCK_FILE="${LOCK_FILE:-/run/lock/stalwart-migrate.lock}"
DISCARD_FILE="$DATA_DIR/stalwart-migrate.discarding"   # outside STATE_DIR, which a discard removes
PG_CONTAINER="${PG_CONTAINER:-stargate-postgres}"
SW_CONTAINER="${SW_CONTAINER:-stargate-stalwart}"

log() { echo "[stalwart-migrate] $*"; }
# `auto` exits 3 when a rollback to 0.16 is safe (nothing migrated yet, or 0.16 ran again since)
# and 4 when 1.x may hold the live store, so start.sh can give the right advice; any command
# exits 5 when another run holds the lock.
DIE_CODE=1
die() { echo "[stalwart-migrate] ERROR: $*" >&2; exit "$DIE_CODE"; }

# Errors are not swallowed: a failed query must never read as "no rows".
psql_q() { docker exec "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -tAc "$1"; }
pg_admin() { docker exec -e PGOPTIONS='-c client_min_messages=warning' "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -qc "$1" >/dev/null; }
net() { docker inspect "$PG_CONTAINER" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' | head -n1; }
# From the container, not .env: .env values carry literal quotes.
pgpass() { docker exec "$PG_CONTAINER" printenv POSTGRES_PASSWORD; }
avail_mb() { echo $(( $(df -Pk "$DATA_DIR" | awk 'NR==2{print $4}') / 1024 )); }

wait_pg() {
  for _ in $(seq 1 150); do   # crash recovery after a power cut can replay WAL for minutes
    # TCP, not the socket: on a fresh volume the init-script server answers on the socket only,
    # and createdb would race the init SQL's CREATE DATABASE.
    if docker exec "$PG_CONTAINER" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  die "$PG_CONTAINER not ready after 300s"
}

# Stalwart creates tables but not databases, and the init SQL only runs on an empty PGDATA.
ensure_target_db() {
  local have
  have="$(psql_q "SELECT count(*) FROM pg_database WHERE datname='$TARGET_DB'")" \
    || die "cannot list the databases on $PG_CONTAINER"
  if [ "$have" = 1 ]; then return 0; fi
  docker exec "$PG_CONTAINER" createdb -U postgres "$TARGET_DB"
  log "created empty $TARGET_DB"
}

# Table count, 0 if the database does not exist. Fails closed: 0 on the source means "nothing to
# migrate". Call as `var="$(db_tables ...)"` on its own line so `set -e` sees a failure.
db_tables() {
  local db=$1 exists n
  exists="$(psql_q "SELECT count(*) FROM pg_database WHERE datname='$db'")" \
    || die "cannot list the databases on $PG_CONTAINER"
  if [ "$exists" != 1 ]; then echo 0; return 0; fi
  n="$(docker exec "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -d "$db" -tAc \
    "SELECT count(*) FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace WHERE c.relkind='r' AND s.nspname='public'")" \
    || die "cannot count the tables in $db"
  case "$n" in ''|*[!0-9]*) die "unexpected table count for $db: '$n'" ;; esac
  echo "$n"
}

# Writing steps run in a named container this process removes on exit (dockerd owns it and would
# outlive a killed start.sh); status/report use an anonymous one so they cannot kill a copy.
MIGRATE_OWNED=0
require_image() { [ -n "$MIGRATE_IMAGE" ] || die "no stalwart-migrate image declared in $COMPOSE_YML"; }
migrate() {
  local rc=0
  MIGRATE_OWNED=1
  docker run --rm --name "$MIGRATE_CONTAINER" --user 0:0 --network "$(net)" \
    -v "$CFG_DIR:/cfg:ro" -v "$STATE_DIR:/state" "$MIGRATE_IMAGE" "$@" || rc=$?
  MIGRATE_OWNED=0
  return "$rc"
}
migrate_ro() {
  require_image
  docker run --rm --user 0:0 --network "$(net)" \
    -v "$CFG_DIR:/cfg:ro" -v "$STATE_DIR:/state" "$MIGRATE_IMAGE" "$@"
}
# `docker run -v` would create missing state dirs as root 755, which a later `auto` mistakes for an attempt.
need_state() { [ -f "$STATE_DIR/state.sqlite" ] || { echo "no migration state in $STATE_DIR"; exit 0; }; }
# The tool's own done mark: set only by a `run --final` that finalized and verified.
final_done() {
  local mark
  [ -f "$STATE_DIR/state.sqlite" ] || return 1
  mark="$(migrate_ro status --state /state --format json 2>/dev/null \
          | jq -r 'select(.meta?) | .meta.final_done // empty')" \
    || die "cannot read the migration status from $STATE_DIR"
  [ -n "$mark" ]
}

# One writer at a time, for the whole run: a migrate container still there while we hold the
# lock was left by a killed run, and is removed.
ensure_exclusive() {
  exec 9>"$LOCK_FILE"
  flock -n 9 || { DIE_CODE=5; die "another stalwart-migrate run is in progress; '$0 status' shows its progress"; }
  docker rm -f "$MIGRATE_CONTAINER" >/dev/null 2>&1 || true
}
trap 'rc=$?; if [ "$MIGRATE_OWNED" = 1 ]; then docker rm -f "$MIGRATE_CONTAINER" >/dev/null 2>&1 || true; fi
      if [ "$rc" -ne 0 ]; then restart_v0; fi
      case "$rc" in 0|3|4) ;; *) if [ "$DIE_CODE" != 1 ]; then exit "$DIE_CODE"; fi ;; esac' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# Fingerprint of the 0.16 store's content, to detect that 0.16 ran again after a rollback: per
# key/value table, row count + hash sum + value length. Table `t` (message bodies, never rewritten
# in place) counts keys and lengths only, so the mail store is not read on every boot. Rows are
# sorted (a parallel UNION ALL returns any order); the 'v2:' prefix marks the formula.
source_fingerprint() {
  local sql rows
  sql="$(docker exec "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -d "$SOURCE_DB" -tAc "
    SELECT string_agg(format(
      'SELECT %L || '':'' || count(*) || '':'' || coalesce(sum((''x'' || substr(md5(%s), 1, 15))::bit(60)::bigint), 0) || '':'' || %s FROM %I',
      c.relname,
      CASE WHEN v.atttypid = 'bytea'::regtype AND c.relname <> 't' THEN 'k || coalesce(v, ''''::bytea)'
           WHEN v.atttypid IS NOT NULL AND v.atttypid <> 'bytea'::regtype THEN 'k || convert_to(coalesce(v::text, ''''), ''UTF8'')'
           ELSE 'k' END,
      CASE WHEN v.atttypid = 'bytea'::regtype THEN 'coalesce(sum(octet_length(v)::bigint), 0)'
           ELSE '0' END,
      c.relname), ' UNION ALL ' ORDER BY c.relname)
    FROM pg_class c JOIN pg_namespace s ON s.oid = c.relnamespace
    JOIN pg_attribute k ON k.attrelid = c.oid AND k.attname = 'k' AND k.atttypid = 'bytea'::regtype
    LEFT JOIN pg_attribute v ON v.attrelid = c.oid AND v.attname = 'v' AND NOT v.attisdropped
    WHERE c.relkind = 'r' AND s.nspname = 'public'")" \
    || die "cannot read the table list of $SOURCE_DB"
  [ -n "$sql" ] || die "$SOURCE_DB has no key/value tables to fingerprint"
  rows="$(docker exec "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -d "$SOURCE_DB" -tAc "$sql")" \
    || die "cannot fingerprint $SOURCE_DB"
  printf 'v2:%s\n' "$(printf '%s\n' "$rows" | LC_ALL=C sort | sha256sum | cut -d' ' -f1)"
}

write_marker() {   # $1 = first line, $2 = fingerprint ("" when there is no 0.16 store)
  mkdir -p "$STATE_DIR" && chmod 700 "$STATE_DIR"
  printf '%s\nsource-fingerprint=%s\n' "$1" "$2" > "$DONE_MARKER.tmp"
  sync "$DONE_MARKER.tmp"   # an empty marker after a power cut would disable rollback detection
  mv "$DONE_MARKER.tmp" "$DONE_MARKER"
  sync "$STATE_DIR"
}
marker_fingerprint() { sed -n 's/^source-fingerprint=//p' "$DONE_MARKER" 2>/dev/null | head -n1; }

store_def() {   # $1 = database, $2 = password; jq escapes it, and it stays off the command line
  PW="$2" jq -nc --arg db "$1" \
    '{"@type": "PostgreSql", host: "postgres", port: 5432, database: $db, authUsername: "postgres",
      authSecret: {"@type": "Value", secret: env.PW}}'
}
write_configs() {
  local pw
  pw="$(pgpass)"
  mkdir -p "$CFG_DIR"
  chmod 700 "$STATE_DIR"   # answers.toml holds secrets in clear text
  store_def "$SOURCE_DB" "$pw" > "$CFG_DIR/source.json"
  store_def "$TARGET_DB" "$pw" > "$CFG_DIR/target.json"
  chmod 600 "$CFG_DIR"/source.json "$CFG_DIR"/target.json
}

# Both databases share one volume: the copy needs the source's size once more (less whatever an
# interrupted attempt already copied), plus a quarter and a floor for WAL.
set_aside_dbs() {
  psql_q "SELECT string_agg(datname, ', ' ORDER BY datname) FROM pg_database WHERE datname LIKE '${SUPERSEDED_DB}%'" || true
}
check_space() {
  local bytes done_bytes=0 src_mb need_mb want_mb avail tgt_tables hint="" aside
  bytes="$(psql_q "SELECT pg_database_size('$SOURCE_DB')")" || die "cannot size $SOURCE_DB"
  tgt_tables="$(db_tables "$TARGET_DB")"
  if [ "$tgt_tables" -gt 0 ]; then   # an empty database still measures a few MB
    done_bytes="$(psql_q "SELECT pg_database_size('$TARGET_DB')")" || die "cannot size $TARGET_DB"
  fi
  src_mb=$(( bytes / 1048576 ))
  need_mb=$(( (bytes - done_bytes) / 1048576 ))
  if [ "$need_mb" -lt 0 ]; then need_mb=0; fi
  want_mb=$(( need_mb + src_mb / 4 + 512 ))
  avail="$(avail_mb)"
  log "source store ${src_mb} MB, $(( done_bytes / 1048576 )) MB already in $TARGET_DB; need ~${want_mb} MB free; have ${avail} MB on $DATA_DIR"
  aside="$(set_aside_dbs)"
  if [ -n "$aside" ]; then
    hint="
   Earlier 1.x stores set aside also occupy this disk: $aside. Drop each one nothing is
   needed from: docker exec $PG_CONTAINER dropdb -U postgres <name>"
  fi
  [ "$avail" -gt "$want_mb" ] \
    || die "not enough free space on $DATA_DIR: the copy needs ~${want_mb} MB, ${avail} MB free${hint}"
}

# `prepare` writes each unanswered question as a commented-out table holding the tool's
# recommended values; accept them all by uncommenting. A table runs from its `# [header]` to the
# first non-comment line, so multi-line values come along; the prose sits above the header.
accept_recommendations() {
  local f="$STATE_DIR/answers.toml" pending
  [ -f "$f" ] || return 0
  pending="$(grep -oE '^# \[[^]]+\]' "$f" 2>/dev/null | sed 's/^# //' \
             | while read -r s; do grep -qxF "$s" "$f" || echo "$s"; done)" || true
  [ -n "$pending" ] || return 0
  awk '
    NR == FNR { if ($0 ~ /^\[/) answered[$0] = 1; next }
    /^# \[/ { hdr = $0; sub(/^# /, "", hdr)
              if (hdr in answered) { inblk = 0; print; next }
              inblk = 1; print hdr; next }
    inblk && /^#/ { sub(/^# ?/, ""); print; next }
    { inblk = 0; print }
  ' "$f" "$f" > "$f.new" && mv "$f.new" "$f"
  while read -r s; do
    [ -n "$s" ] && log "accepted the recommended answer for $s"
  done <<< "$pending"
}

answer_prepare_questions() {
  # The first pass only records the questions and fails while any is unanswered.
  migrate prepare --source /cfg/source.json --state /state --non-interactive >/dev/null 2>&1 || true
  accept_recommendations
  migrate prepare --source /cfg/source.json --state /state --non-interactive \
    || die "prepare failed; its output above says why. Unanswered questions, if any, are in
   $STATE_DIR/answers.toml (see $STATE_DIR/prepare-report.txt)."
}

running_v0() {
  case "$(docker inspect -f '{{.State.Running}}|{{.Config.Image}}' "$SW_CONTAINER" 2>/dev/null)" in
    true\|*:v0.*) return 0 ;;
  esac
  return 1
}

# A live 0.16 (update.sh) stopped by this run is started again if the run fails.
V0_STOPPED=0
stop_stalwart() {
  if running_v0; then V0_STOPPED=1; fi
  docker stop "$SW_CONTAINER" >/dev/null 2>&1 || true
  [ "$(docker inspect -f '{{.State.Running}}' "$SW_CONTAINER" 2>/dev/null || true)" != true ] \
    || die "cannot stop $SW_CONTAINER; refusing to go on while 0.16 may still write its store"
}
restart_v0() {
  if [ "$V0_STOPPED" = 1 ]; then docker start "$SW_CONTAINER" >/dev/null 2>&1 || true; V0_STOPPED=0; fi
}

# Only a 1.x Stalwart uses $TARGET_DB; a running 0.16 one (update.sh) keeps serving mail.
stop_v1_stalwart() {
  local img
  img="$(docker inspect -f '{{.Config.Image}}' "$SW_CONTAINER" 2>/dev/null || true)"
  case "$img" in *:v0.*) return 0 ;; esac
  docker stop "$SW_CONTAINER" >/dev/null 2>&1 || true
}

# Leave an empty target and no migration state. `keep` sets a live copy aside as $SUPERSEDED_DB
# (one generation, only if the new copy still fits beside it); `drop` leaves an earlier superseded
# store alone. The intent is recorded first so an interrupted run is finished by the next one.
discard_copy() {   # $1 = keep | drop
  local tgt
  stop_v1_stalwart
  if [ "${1:-drop}" = keep ]; then
    tgt="$(db_tables "$TARGET_DB")"
    if [ "$tgt" -gt 0 ]; then keep_plan >/dev/null; fi   # refuses before anything changes
  fi
  printf '%s\n' "${1:-drop}" > "$DISCARD_FILE.tmp"
  sync "$DISCARD_FILE.tmp"
  mv "$DISCARD_FILE.tmp" "$DISCARD_FILE"
  sync "$DATA_DIR"
  finish_discard
}

# Prints `keep-both` if the new copy fits with an older set-aside store kept too, `rename` if it
# fits once that one is dropped, `drop` if only without the current store either; dies, before
# anything is dropped, if it would not fit even then.
keep_plan() {
  local bytes sup=0 tgt want_mb have_mb sup_mb tgt_mb has_sup
  bytes="$(psql_q "SELECT pg_database_size('$SOURCE_DB')")" || die "cannot size $SOURCE_DB"
  tgt="$(psql_q "SELECT pg_database_size('$TARGET_DB')")" || die "cannot size $TARGET_DB"
  has_sup="$(psql_q "SELECT count(*) FROM pg_database WHERE datname='$SUPERSEDED_DB'")" \
    || die "cannot list the databases on $PG_CONTAINER"
  if [ "$has_sup" = 1 ]; then
    sup="$(psql_q "SELECT pg_database_size('$SUPERSEDED_DB')")" || die "cannot size $SUPERSEDED_DB"
  fi
  want_mb=$(( bytes * 5 / 4 / 1048576 + 512 ))
  have_mb="$(avail_mb)"; sup_mb=$(( sup / 1048576 )); tgt_mb=$(( tgt / 1048576 ))
  if [ "$has_sup" = 1 ] && [ "$have_mb" -gt "$want_mb" ]; then echo keep-both
  elif [ $(( have_mb + sup_mb )) -gt "$want_mb" ]; then echo rename
  elif [ $(( have_mb + sup_mb + tgt_mb )) -gt "$want_mb" ]; then echo drop
  else die "not enough free space on $DATA_DIR to copy the 0.16 store again (~${want_mb} MB) even after
   dropping the earlier 1.x stores ($TARGET_DB, $SUPERSEDED_DB); ${have_mb} MB free. Nothing was
   dropped. Other set-aside stores: $(set_aside_dbs). Free space on $DATA_DIR, then restart:
   systemctl restart stargate"
  fi
}

# Every step can be repeated: once the store has been moved, $TARGET_DB has no tables left.
finish_discard() {
  local mode tgt plan old
  mode="$(head -n1 "$DISCARD_FILE" 2>/dev/null || true)"
  tgt="$(db_tables "$TARGET_DB")"
  if [ "$tgt" -gt 0 ]; then
    if [ "$mode" != drop ]; then   # anything unreadable is treated as keep
      plan="$(keep_plan)"
      if [ "$plan" = keep-both ]; then
        old="${SUPERSEDED_DB}_$(date -u +%Y%m%d%H%M%S)"
        pg_admin "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$SUPERSEDED_DB'" || true
        pg_admin "ALTER DATABASE \"$SUPERSEDED_DB\" RENAME TO \"$old\"" || die "cannot rename $SUPERSEDED_DB"
        log "kept the older set-aside 1.x store as $old"
      else
        if [ "$(psql_q "SELECT count(*) FROM pg_database WHERE datname='$SUPERSEDED_DB'" || true)" = 1 ]; then
          log "no room to keep the older set-aside 1.x store as well: dropping $SUPERSEDED_DB"
        fi
        pg_admin "DROP DATABASE IF EXISTS \"$SUPERSEDED_DB\" WITH (FORCE)" || die "cannot drop $SUPERSEDED_DB"
      fi
      if [ "$plan" != drop ]; then
        pg_admin "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$TARGET_DB'" || true
        pg_admin "ALTER DATABASE \"$TARGET_DB\" RENAME TO \"$SUPERSEDED_DB\"" || die "cannot set $TARGET_DB aside"
        log "kept the previous 1.x store as $SUPERSEDED_DB. Nothing uses it; once it is certain"
        log "nothing in it is needed: docker exec $PG_CONTAINER dropdb -U postgres $SUPERSEDED_DB"
      else
        log "no room to keep the previous 1.x store beside a new copy: dropping it"
        pg_admin "DROP DATABASE IF EXISTS \"$TARGET_DB\" WITH (FORCE)" || die "cannot drop $TARGET_DB"
      fi
    else
      pg_admin "DROP DATABASE IF EXISTS \"$TARGET_DB\" WITH (FORCE)" || die "cannot drop $TARGET_DB"
    fi
  fi
  rm -rf "$STATE_DIR"
  rm -f "$DISCARD_FILE"
  ensure_target_db
}

resume_discard() {
  if [ -f "$DISCARD_FILE" ]; then
    DIE_CODE=3
    log "finishing an interrupted discard of $TARGET_DB"
    stop_v1_stalwart
    finish_discard
  fi
}

do_migration() {
  require_image
  if ! docker image inspect "$MIGRATE_IMAGE" >/dev/null 2>&1; then
    log "$MIGRATE_IMAGE is not loaded; trying to pull it"
    timeout 300 docker pull -q "$MIGRATE_IMAGE" >/dev/null 2>&1 || die \
      "$MIGRATE_IMAGE is not loaded and cannot be pulled. On the appliance it is baked into the
   OS image and loaded on every boot: reboot, or run /usr/libexec/verimesh-preload-images."
  fi
  ensure_target_db
  local fp final=0
  if final_done; then
    final=1
    # The final run is one-shot and already done: only verify -- unless 0.16 ran again since
    # (that boot rolled back), which makes the copy stale. A live 0.16 (update.sh) is stopped
    # BEFORE fingerprinting so no later write goes unseen; restarted if a re-copy follows.
    stop_stalwart
    fp="$(source_fingerprint)"
    if [ "$fp" = "$(cat "$FINAL_FP" 2>/dev/null || true)" ]; then
      log "the final run already completed; only the verification is outstanding"
    else
      log "$SOURCE_DB has changed since the final run: 0.16 ran again after a rollback."
      log "dropping the unverified 1.x copy in $TARGET_DB and copying the current 0.16 store"
      discard_copy drop
      restart_v0
      final=0
    fi
  fi
  write_configs
  if [ "$final" = 0 ]; then copy_store; fi
  verify_and_mark
}

copy_store() {
  check_space
  answer_prepare_questions
  log "copying $SOURCE_DB -> $TARGET_DB"
  # `run` is resumable, `--final` is not: the bulk copy goes first so a retry resumes it.
  migrate run --source /cfg/source.json --target /cfg/target.json --state /state \
    || die "the copy failed; the tool's output above says why. See also $STATE_DIR/logs (kept
   across a rollback), or on the 1.x deployment '$0 report error'. If it refused the store's
   version: the tool accepts ONLY a Stalwart 0.16.27 store. On a switched appliance: roll back,
   update to a release with Stalwart 0.16.27, then switch again. After a restore: update the
   system the backup came from to such a release, take a new backup and restore that one instead."
  final_run
}

# A live 0.16 (update.sh) is stopped here for the one-shot pass, after the cheaper steps above.
final_run() {
  local fp
  stop_stalwart
  # Recorded before the pass, with 0.16 already stopped: the tool's done mark must never exist
  # without it, or an interrupted run would look like a rollback.
  fp="$(source_fingerprint)"
  printf '%s\n' "$fp" > "$FINAL_FP.tmp"
  sync "$FINAL_FP.tmp"   # empty after a power cut, it would read as "0.16 ran again"
  mv "$FINAL_FP.tmp" "$FINAL_FP"
  sync "$STATE_DIR"
  migrate run --final --yes --source /cfg/source.json --target /cfg/target.json --state /state \
    || die "the final run failed; see $STATE_DIR/logs (kept across a rollback), or on the 1.x deployment
   '$0 report error' and '$0 report verify'"
  final_done || die "the final run did not mark the migration done -- refusing to go on"
}

# Stalwart 1.2.2 replaced the relay routes' authUsername/authSecret with `auth`, which the copy does
# not fill, and 0.16 returns the secret masked, so it is read from the frozen 0.16 store (table s,
# key prefix 00 43 = MtaRoute): version 00, variant (0 Mx, 1 Relay, 2 Local); a Relay holds address,
# authSecret (0 none, 1 value, 2 env var, 3 file, then a string), authUsername (0 | 1 + string), port,
# 3 flag bytes, name, description (0 | 1 + string). Strings: varint length + UTF-8.
_hx=""; _p=0
rd_byte() { local b="${_hx:$((_p * 2)):2}"; [ "${#b}" = 2 ] || return 1; _p=$((_p + 1)); REPLY=$((16#$b)); }
rd_varint() {
  local v=0 s=0
  while :; do
    rd_byte || return 1
    v=$(( v | ((REPLY & 127) << s) ))
    [ $((REPLY & 128)) = 0 ] && break
    s=$((s + 7)); [ "$s" -le 28 ] || return 1
  done
  REPLY=$v
}
rd_str() {
  local n h
  rd_varint || return 1; n=$REPLY
  [ "$n" -le 65536 ] && [ $(( (_p + n) * 2 )) -le "${#_hx}" ] || return 1
  h="${_hx:$((_p * 2)):$((n * 2))}"; _p=$((_p + n))
  if [[ "$h" =~ ^(..)*00 ]]; then return 1; fi
  REPLY="$(printf '%b' "$(sed 's/../\\x&/g' <<<"$h")"; printf x)"; REPLY="${REPLY%x}"
}
# $1 = record hex. Sets R_NAME R_USER R_KIND R_VAL. Returns 0 for a Relay, 3 for another variant, 1 if unreadable.
parse_route() {
  _hx=$1; _p=0
  rd_byte && [ "$REPLY" = 0 ] || return 1
  rd_byte || return 1
  case $REPLY in 1) ;; 0|2) return 3 ;; *) return 1 ;; esac
  rd_str || return 1
  rd_byte || return 1; R_KIND=$REPLY; R_VAL=""
  case $R_KIND in 0) ;; 1|2|3) rd_str || return 1; R_VAL=$REPLY ;; *) return 1 ;; esac
  rd_byte || return 1
  case $REPLY in 0) R_USER="" ;; 1) rd_str || return 1; R_USER=$REPLY ;; *) return 1 ;; esac
  rd_varint || return 1
  _p=$((_p + 3))
  rd_str || return 1; R_NAME=$REPLY
  rd_byte || return 1
  case $REPLY in 0) ;; 1) rd_str || return 1 ;; *) return 1 ;; esac
  [ $((_p * 2)) = "${#_hx}" ]
}

# Secrets stay out of argv (jq reads them from its environment) and of the log; the file is 600.
capture_relay_creds() {
  local rows hex rc unreadable=0 n
  rows="$(docker exec "$PG_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -d "$SOURCE_DB" -tAc \
    "SELECT encode(v, 'hex') FROM s WHERE substr(k, 1, 2) = '\x0043'")" \
    || die "cannot read the outbound routes from $SOURCE_DB"
  rm -f "$RELAY_FILE" "$RELAY_FILE.tmp" "$RELAY_FILE.lines"
  ( umask 077; : > "$RELAY_FILE.lines" )
  while IFS= read -r hex; do
    [ -n "$hex" ] || continue
    rc=0; parse_route "$hex" || rc=$?
    case $rc in
      3) continue ;;
      1) unreadable=$((unreadable + 1)); continue ;;
    esac
    if [ "$R_KIND" = 0 ] && [ -z "$R_USER" ]; then continue; fi
    if [ "$R_KIND" = 2 ] || [ "$R_KIND" = 3 ]; then
      log "WARNING: relay route '$R_NAME' takes its secret from an environment variable or a file; its login is not carried over"
      continue
    fi
    if [ -z "$R_USER" ] || [ "$R_KIND" = 0 ] || [ -z "$R_VAL" ]; then
      log "WARNING: relay route '$R_NAME' has an incomplete login (username or secret missing) in 0.16; it is left without authentication"
      continue
    fi
    R_N="$R_NAME" R_U="$R_USER" R_V="$R_VAL" jq -nc \
      '{name: env.R_N, username: env.R_U, secret: {"@type": "Value", secret: env.R_V}}' >> "$RELAY_FILE.lines" \
      || die "cannot record the credentials of relay route '$R_NAME'"
  done <<< "$rows"
  R_USER=""; R_VAL=""
  if [ "$unreadable" -gt 0 ]; then
    log "WARNING: $unreadable outbound route record(s) in $SOURCE_DB could not be read; relay credentials on them, if any, are not carried over"
  fi
  n="$(wc -l < "$RELAY_FILE.lines")"
  if [ "$n" -gt 0 ]; then
    ( umask 077; jq -s . "$RELAY_FILE.lines" > "$RELAY_FILE.tmp" ) || die "cannot write $RELAY_FILE"
    sync "$RELAY_FILE.tmp"
    mv "$RELAY_FILE.tmp" "$RELAY_FILE"
    sync "$STATE_DIR"
    log "read the login of $n relay route(s) from $SOURCE_DB; they are set on the migrated routes once Stalwart 1.x runs"
  fi
  rm -f "$RELAY_FILE.lines"
}

verify_and_mark() {
  local fp
  capture_relay_creds
  migrate verify --full --source /cfg/source.json --target /cfg/target.json --state /state \
    || die "verification of $TARGET_DB failed -- refusing to call this migrated.
   See $STATE_DIR/logs (kept across a rollback). On the 1.x deployment: '$0 report verify';
   if it keeps failing, '$0 reset' drops the copy so the next bring-up starts over."
  # The snapshot the copy was made from, so anything 0.16 took after it still counts as a change.
  fp="$(cat "$FINAL_FP" 2>/dev/null || true)"
  [ -n "$fp" ] || fp="$(source_fingerprint)"
  write_marker "Migrated and verified on $(date -u '+%Y-%m-%dT%H:%M:%SZ')." "$fp"
  touch "$SEED_FLAG" "$UNUSED_FLAG"   # the next bring-up re-seeds the default roles' permissions, once
  log "migration complete and verified; $SOURCE_DB kept untouched for rollback"
}

cmd_auto() {
  if [ -f "$DONE_MARKER" ]; then DIE_CODE=4; else DIE_CODE=3; fi
  ensure_exclusive
  wait_pg
  ensure_target_db   # also on a fresh install, where nothing is migrated
  resume_discard

  local src tgt was now
  src="$(db_tables "$SOURCE_DB")"
  tgt="$(db_tables "$TARGET_DB")"
  # Migration state with no 1.x store behind it (an attempt refused or interrupted before the copy,
  # or Postgres restored or reset meanwhile, e.g. by restore.sh or purge.sh): discarded. Answers
  # edited by hand after a failed prepare are kept.
  if [ "$tgt" -eq 0 ] && [ -n "$(find "$STATE_DIR" -mindepth 1 -maxdepth 1 ! -name answers.toml 2>/dev/null)" ]; then
    log "migration state found but $TARGET_DB is empty (an attempt that never copied, or Postgres was restored or reset): discarding it"
    find "$STATE_DIR" -mindepth 1 -maxdepth 1 ! -name answers.toml -exec rm -rf {} +
    DIE_CODE=3
  fi
  if [ -f "$DONE_MARKER" ]; then
    was="$(marker_fingerprint)"
    if [ "$src" -eq 0 ] || [ -z "$was" ]; then
      log "already migrated ($(head -n1 "$DONE_MARKER")); nothing to do"
      return 0
    fi
    # update.sh after a downgrade: a live 0.16 could take mail after the snapshot, so stop it
    # first (update.sh replaces it with 1.x next anyway). Restarted below if a re-copy follows.
    if running_v0; then stop_stalwart; fi
    now="$(source_fingerprint)"
    if [ "$now" = "$was" ]; then
      log "already migrated ($(head -n1 "$DONE_MARKER")); $SOURCE_DB unchanged since; nothing to do"
      return 0
    fi
    # Only 0.16 writes the source, so after a rollback it holds mail the 1.x copy lacks.
    log "$SOURCE_DB has changed since the cutover: 0.16 ran again after a rollback."
    DIE_CODE=3   # 0.16 holds the current mail now
    if [ -f "$UNUSED_FLAG" ]; then
      # 1.x never started on this copy, so it holds nothing 0.16 lacks.
      log "the copy in $TARGET_DB never ran under 1.x: dropping it"
      discard_copy drop
    else
      log "setting the stale 1.x copy in $TARGET_DB aside and migrating the current 0.16 store"
      discard_copy keep
    fi
    restart_v0
  fi

  if [ "$src" -eq 0 ]; then
    log "no 0.16 store in $SOURCE_DB; leaving $TARGET_DB to Stalwart 1.x"
    return 0
  fi

  tgt="$(db_tables "$TARGET_DB")"
  if [ "$tgt" -gt 0 ]; then
    if [ ! -f "$STATE_DIR/state.sqlite" ]; then DIE_CODE=4; fi   # it may be the live store
    [ -f "$STATE_DIR/state.sqlite" ] || die \
      "$TARGET_DB already has $tgt tables but there is no migration state to resume.
   Two causes, with OPPOSITE remedies -- do not guess (both run on the 1.x deployment):
     * a complete 1.x store without its migration record (restored by hand, or a box that ran
       1.x from a fresh install before a 0.16 image bootstrapped its own store): '$0 mark-migrated'
     * an interrupted copy that lost its state directory: '$0 reset' to copy again
   'reset' re-copies from $SOURCE_DB, which is frozen as of the cutover, so running it on a
   restored 1.x store would discard every message delivered since."
    log "resuming an interrupted migration into $TARGET_DB"
  fi

  log "migrating the 0.16 store before Stalwart 1.x starts"
  do_migration
}

# Run by start.sh/update.sh once Stalwart 1.x is up. Only a route that still has no authentication is
# touched, so a re-run after a power cut, or a login mtaconf set meanwhile, is left alone. Any failure
# exits non-zero with the file kept, so the next run finishes it.
cmd_apply_relay_creds() {
  local img net admin pw routes got n=0 failed=0 entry name rid atype out
  [ -f "$RELAY_FILE" ] && [ -f "$DONE_MARKER" ] || return 0
  DIE_CODE=4
  ensure_exclusive
  case "$(docker inspect -f '{{.Config.Image}}' "$SW_CONTAINER" 2>/dev/null || true)" in
    ''|*:v0.*) die "$SW_CONTAINER is not running Stalwart 1.x; the relay route credentials cannot be applied" ;;
  esac
  img="$(docker inspect -f '{{.Config.Image}}' "$CLI_CONTAINER" 2>/dev/null)" \
    || die "$CLI_CONTAINER is missing; its image carries the Stalwart CLI that sets the relay route credentials"
  net="$(docker inspect "$SW_CONTAINER" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' | head -n1)"
  admin="$(docker exec "$SW_CONTAINER" printenv STALWART_RECOVERY_ADMIN)" || die "cannot read the Stalwart admin login"
  pw="${admin#*:}"
  sw_cli() {
    STALWART_PASSWORD="$pw" docker run --rm -i --network "$net" -e HOME=/tmp -e STALWART_PASSWORD \
      --entrypoint "$CLI_BIN" "$img" --url "http://$SW_CONTAINER:8080" --user "${admin%%:*}" "$@"
  }
  got=0
  for _ in $(seq 1 60); do
    if routes="$(sw_cli query MtaRoute --json --fields name,auth 2>/dev/null </dev/null)"; then got=1; break; fi
    sleep 3
  done
  [ "$got" = 1 ] || die "cannot read the outbound routes from $SW_CONTAINER after 180s"
  while IFS= read -r entry; do
    name="$(jq -r .name <<<"$entry")"
    rid="$(jq -r --arg n "$name" 'select(.name == $n and .auth != null) | .id' <<<"$routes" | head -n1)"
    if [ -z "$rid" ]; then
      log "WARNING: relay route '$name' is not a relay route on 1.x; its 0.16 login is not carried over"
      continue
    fi
    atype="$(jq -r --arg n "$name" 'select(.name == $n) | .auth["@type"]' <<<"$routes" | head -n1)"
    [ "$atype" = None ] || continue
    if out="$(jq -c '{auth: {"@type": "Basic", username: .username, secret: .secret}}' <<<"$entry" \
              | sw_cli update MtaRoute "$rid" --stdin 2>&1)"; then
      n=$((n + 1))
    else
      log "ERROR: could not set the login of relay route '$name': $(head -c 300 <<<"$out" | tr '\n' ' ')"
      failed=1
    fi
  done < <(jq -c '.[]' "$RELAY_FILE")
  [ "$failed" = 0 ] || die "the relay route credentials were not all applied; the next bring-up retries"
  # Route changes only take effect on a reload; kept pending until it succeeds, also when nothing was set.
  sw_cli create action/ReloadSettings --json '{}' </dev/null >/dev/null 2>&1 \
    || die "cannot reload the Stalwart settings; the next bring-up retries"
  rm -f "$RELAY_FILE"
  sync "$STATE_DIR"
  log "set the 0.16 login on $n relay route(s)"
}

cmd_mark_migrated() {
  local tgt src fp="" force="${1:-}"
  ensure_exclusive
  wait_pg
  resume_discard
  tgt="$(db_tables "$TARGET_DB")"
  [ "$tgt" -gt 0 ] || die "$TARGET_DB has no tables; there is no 1.x store here to mark as migrated"
  if [ -f "$DONE_MARKER" ]; then log "already marked migrated; nothing to do"; return 0; fi
  if [ -f "$STATE_DIR/state.sqlite" ] && [ "$force" != --force ]; then
    die "a copy into $TARGET_DB was started here and has not been verified, so it may be partial.
   Let the next bring-up finish it (systemctl restart stargate); '$0 mark-migrated --force' only
   if $TARGET_DB is known to be complete."
  fi
  src="$(db_tables "$SOURCE_DB")"
  if [ "$src" -gt 0 ]; then
    if running_v0; then log "stopping the 0.16 Stalwart: $TARGET_DB is the live store from now on"; stop_stalwart; fi
    fp="$(source_fingerprint)"
  fi
  write_marker "Marked migrated on $(date -u '+%Y-%m-%dT%H:%M:%SZ') without copying: $TARGET_DB was asserted to be a complete 1.x store." "$fp"
  log "recorded $DONE_MARKER; the next bring-up will leave $TARGET_DB alone"
}

cmd_reset() {
  local src force="${1:-}"
  ensure_exclusive
  wait_pg
  resume_discard
  src="$(db_tables "$SOURCE_DB")"
  [ "$src" -gt 0 ] || die "$SOURCE_DB has no store to migrate from; refusing to drop $TARGET_DB"
  if [ -f "$DONE_MARKER" ]; then
    [ "$force" = --force ] || die "this box is migrated: $TARGET_DB is the LIVE 1.x store, and a reset
   re-copies $SOURCE_DB as of the cutover, losing all mail received since. If that is really
   intended: '$0 reset --force' (sets the live store aside as $SUPERSEDED_DB if space allows)."
    log "setting the live 1.x store aside and dropping the migration state (--force)"
    discard_copy keep
  else
    log "dropping $TARGET_DB and the migration state so the next bring-up copies again"
    discard_copy drop
  fi
  log "done -- restart the stack (systemctl restart stargate) to migrate again"
}

# update.sh: the final pass stopped 0.16 and the 1.x bring-up then failed -- start it again so
# mail keeps flowing. The caller checks the container still runs 0.16.
cmd_restart_016() {
  if ! docker inspect "$SW_CONTAINER" >/dev/null 2>&1; then
    log "$SW_CONTAINER is not present; nothing to restart"
    return 0
  fi
  if docker start "$SW_CONTAINER" >/dev/null 2>&1; then
    log "restarted $SW_CONTAINER so mail keeps flowing until the 1.x bring-up is fixed"
  else
    log "cannot start $SW_CONTAINER"
  fi
}

cmd_preflight() {
  local src tgt
  wait_pg
  require_image
  docker image inspect "$MIGRATE_IMAGE" >/dev/null 2>&1 || die "$MIGRATE_IMAGE is not loaded"
  log "migrate image: $MIGRATE_IMAGE"
  src="$(db_tables "$SOURCE_DB")"
  tgt="$(db_tables "$TARGET_DB")"
  log "$SOURCE_DB tables: $src; $TARGET_DB tables: $tgt"
  if [ -f "$DONE_MARKER" ]; then log "completion marker present: $DONE_MARKER"; fi
  check_space
  log "preflight OK"
}

case "${1:-}" in
  auto)          cmd_auto ;;
  reset)         shift; cmd_reset "$@" ;;
  mark-migrated) shift; cmd_mark_migrated "$@" ;;
  preflight)     cmd_preflight ;;
  status)        need_state; migrate_ro status --state /state ;;
  report)        shift; need_state; migrate_ro report --state /state --severity "${1:-warning}" --limit "${2:-50}" ;;
  restart-016)   cmd_restart_016 ;;
  seed-roles)    [ -f "$SEED_FLAG" ] ;;
  seed-roles-done) rm -f "$SEED_FLAG" "$UNUSED_FLAG" ;;   # after a bring-up that succeeded
  copy-started)   # once 1.x has started on the copy it may hold mail, even if the bring-up then failed
    if [ -f "$UNUSED_FLAG" ]; then
      case "$(docker inspect -f '{{.State.StartedAt}}|{{.Config.Image}}' "$SW_CONTAINER" 2>/dev/null || true)" in
        ''|0001-*|*:v0.*) ;;
        *) rm -f "$UNUSED_FLAG" ;;
      esac
    fi ;;
  apply-relay-creds) cmd_apply_relay_creds ;;
  *) echo "usage: $0 {auto|preflight|status|report|reset [--force]|mark-migrated [--force]|restart-016|seed-roles[-done]|copy-started|apply-relay-creds}" >&2; exit 2 ;;
esac
