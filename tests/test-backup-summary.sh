#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$here/../docker-compose/scripts" && pwd)"
VAULT_IMAGE="$(grep -m1 -oE 'hashicorp/vault:[^" ]+' "$here/../docker-compose/docker-compose.yml")"
PG_IMAGE="$(grep -m1 -oE '^\s*image:\s*"?postgres:[^" ]+' "$here/../docker-compose/docker-compose.yml" | sed -E 's/^\s*image:\s*"?//')"
[ -n "$PG_IMAGE" ] || { echo "ERROR: no postgres image in docker-compose.yml" >&2; exit 1; }
. "$SCRIPTS_DIR/lib/vault-kv.sh"

fail() { echo "FAIL: $*"; exit 1; }

for c in stargate-postgres stargate-vault; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
    echo "ERROR: a container named $c already exists -- refusing to touch it. Remove it and re-run." >&2
    exit 1
  fi
done

root="$(mktemp -d)"
export STARGATE_DATA_DIR="$root"
cleanup() {
  docker rm -f stargate-postgres stargate-vault > /dev/null 2>&1 || true
  rm -rf "$root"
}
trap cleanup EXIT

docker run -d --name stargate-postgres -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=p \
  -e POSTGRES_HOST_AUTH_METHOD=trust "$PG_IMAGE" > /dev/null
docker run -d --name stargate-vault -e VAULT_DEV_ROOT_TOKEN_ID=root "$VAULT_IMAGE" > /dev/null

vx() { docker exec -e VAULT_TOKEN=root -e VAULT_ADDR=http://127.0.0.1:8200 stargate-vault vault "$@"; }

for _ in $(seq 1 30); do
  docker exec stargate-postgres pg_isready -U postgres > /dev/null 2>&1 && vx status > /dev/null 2>&1 && break
  sleep 1
done
docker exec stargate-postgres pg_isready -U postgres > /dev/null 2>&1 || fail "postgres did not come up"
vx status > /dev/null 2>&1 || fail "dev Vault did not come up"

for db in policy dashboard; do
  docker exec stargate-postgres createdb -U postgres "$db"
done
for m in "${VAULT_KV_MOUNTS[@]}"; do
  vx secrets enable -path="$m" kv-v2 > /dev/null
done
vx kv put secret-mailauth/dkim/example.com/sel1 private_key=dkim-key > /dev/null
vx kv put secret-mtaconf/stalwart/tls-key/t1 pem=tls-pem > /dev/null

bash "$SCRIPTS_DIR/init-data-layout.sh" > /dev/null 2>&1
printf 'WG_PRIVATE_KEY="k"\n' > "$root/vereign/customer-config.sh"
printf 'POSTGRES_USER=postgres\nPOSTGRES_PASSWORD=p\nVAULT_TOKEN_BACKUP=root\n' > "$root/vereign/.env"
echo '{}' > "$root/vereign/secrets/vault-keys.json"
echo csr > "$root/vereign/secrets/signing-key.csr"
echo cert > "$root/vereign/secrets/signing.crt"

run_backup() {
  local label=$1
  RC=0
  bash "$SCRIPTS_DIR/backup.sh" --label "$label" > "$root/$label.out" 2> "$root/$label.err" || RC=$?
  ARCHIVE=$(ls "$root"/backups/*_"$label".tar.gz 2> /dev/null | head -1) || true
  [ -n "$ARCHIVE" ] || fail "$label: no archive written (exit $RC): $(cat "$root/$label.err")"
  MANIFEST=$(tar -xzOf "$ARCHIVE" --wildcards '*/manifest.json')
}

expect_out() { grep -qF -- "$2" "$root/$1.out" || fail "$1: summary lacks '$2'"; }
expect_no_out() { ! grep -qF -- "$2" "$root/$1.out" || fail "$1: summary should not contain '$2'"; }
expect_manifest() { [ "$(jq -c "$1" <<< "$MANIFEST")" = "$2" ] || fail "$3: manifest $1 is $(jq -c "$1" <<< "$MANIFEST"), expected $2"; }

run_backup complete
[ "$RC" -eq 0 ] || fail "complete: exit $RC, expected 0: $(cat "$root/complete.err")"
expect_out complete "• Individual database dumps: 2"
expect_out complete "• Vault unseal keys and tokens"
expect_out complete "• Vault KV secrets: 2"
expect_out complete "      S/MIME keys: 0"
expect_out complete "      WireGuard key: 0"
expect_out complete "      TLS keys and SMTP passwords: 1"
expect_out complete "      DKIM/ARC keys: 1"
expect_no_out complete "DKIM/ARC and TLS keys, WG key"
expect_manifest '.contents.vault_secrets' 2 complete
expect_manifest '.contents.vault_secrets_complete' true complete
expect_out complete "• Customer configuration (with WireGuard key)"
expect_out complete "• S/MIME CSR, certificates: 1"
expect_manifest '.contents.database.individual_dumps' 2 complete
expect_manifest '.contents.vault_keys' true complete
expect_manifest '.contents.customer_config' true complete
expect_manifest '.contents.smime_csr' true complete

mv "$root/vereign/secrets/vault-keys.json" "$root/vault-keys.json"
run_backup no-vault-keys
[ "$RC" -eq 0 ] || fail "no-vault-keys: exit $RC, expected 0: $(cat "$root/no-vault-keys.err")"
expect_out no-vault-keys "✗ Vault unseal keys and tokens: NOT in this archive"
expect_no_out no-vault-keys "• Vault unseal keys and tokens"
expect_manifest '.contents.vault_keys' false no-vault-keys
mv "$root/vault-keys.json" "$root/vereign/secrets/vault-keys.json"

printf 'WG_PRIVATE_KEY=""\n' > "$root/vereign/customer-config.sh"
rm "$root/vereign/secrets/signing-key.csr"
run_backup no-wg-key
[ "$RC" -eq 0 ] || fail "no-wg-key: exit $RC, expected 0: $(cat "$root/no-wg-key.err")"
expect_out no-wg-key "• Customer configuration (no WireGuard key)"
expect_out no-wg-key "- S/MIME CSR: none, certificates: 1"
expect_manifest '.contents.smime_csr' false no-wg-key

cp "$root/vereign/.env" "$root/env.saved"
printf 'POSTGRES_USER=postgres\nPOSTGRES_PASSWORD=p\n' > "$root/vereign/.env"
run_backup no-vault-token
[ "$RC" -eq 3 ] || fail "no-vault-token: exit $RC, expected 3"
expect_out no-vault-token "✗ Vault KV secrets: INCOMPLETE, 0 backed up"
expect_no_out no-vault-token "      S/MIME keys:"
expect_no_out no-vault-token "      DKIM/ARC keys:"
expect_manifest '.contents.vault_secrets' 0 no-vault-token
expect_manifest '.contents.vault_secrets_complete' false no-vault-token
mv "$root/env.saved" "$root/vereign/.env"

mv "$root/vereign/customer-config.sh" "$root/customer-config.sh"
run_backup no-config
[ "$RC" -eq 3 ] || fail "no-config: exit $RC, expected 3"
expect_out no-config "✗ Customer configuration: MISSING, restore.sh will reject this archive"
expect_no_out no-config "• Customer configuration"
grep -qF "customer-config.sh is not in this archive" "$root/no-config.err" \
  || fail "no-config: stderr lacks the customer-config.sh error: $(cat "$root/no-config.err")"
expect_manifest '.contents.customer_config' false no-config
expect_manifest '.contents.vault_secrets_complete' true no-config

echo "PASS"
