# Tests

Shell tests for the scripts in `docker-compose/scripts/`. Each test is a standalone Bash
script: it prints `PASS` and exits 0 when everything holds, and otherwise exits non-zero with a
`FAIL:` or error message naming the first broken assertion.

The tests are not run in CI. Run the ones that cover a script before you change it and again after.

## Requirements

- `bash`, `jq` and GNU coreutils.
- Docker, for the tests marked below. They pull the Vault and `gateway-init` images pinned in
  `docker-compose/docker-compose.yml`, and `postgres:18-alpine`.
- No root. Scratch data goes to `mktemp` directories or `/tmp/sg-*`; some tests leave their
  `/tmp/sg-*` directory behind, and it is safe to delete.

The backup and Vault KV tests start throwaway containers named `stargate-postgres` and
`stargate-vault`, because the scripts under test address them by those names. They refuse to start
if a container with that name already exists, and remove their containers on exit.
`test-init-vault-guard.sh` uses its own uniquely named containers and network. Do not run the
Docker tests on a Gateway host, and run them one at a time, not in parallel.

## Running

```bash
bash tests/test-backup-summary.sh

for t in tests/test-*.sh; do echo "== $t"; bash "$t" || break; done
```

## What each test covers

| Test | Covers | Docker |
| --- | --- | --- |
| `test-paths.sh` | `lib/paths.sh` puts every path under `STARGATE_DATA_DIR` and defines `compose()` | - |
| `test-init-data-layout.sh` | `init-data-layout.sh` creates the full `/var/data` tree and can run twice | - |
| `test-readonly-tree.sh` | `init-data-layout.sh` writes nothing under the read-only `docker-compose/` tree | - |
| `test-reset-stateful-storage.sh` | `reset_stateful_storage` in `restore.sh` empties and recreates `vault/`, `postgres/` and `seaweedfs/`, and keeps everything else | - |
| `test-vault-tokens.sh` | `lib/vault-tokens.sh` writes the per-service tokens into `.env`: no root token left, no duplicate lines, mode 600, `.env` untouched when the tokens file is missing | - |
| `test-vault-policies.sh` | `policy_hcl` in `init-vault.sh`: the dashboard's write-only rules for the Stalwart submission, relay and TLS key paths (it can delete what it writes, never read TLS keys), all limited to `secret-mtaconf` | - |
| `test-vault-kv-nested.sh` | `lib/vault-kv.sh` backs up and restores nested KV secrets (TLS, DKIM, ARC keys), counts them per store, and does not count failed imports | Vault |
| `test-init-vault-guard.sh` | `init-vault.sh` initializes a fresh Vault, unseals with the same keys after a restart, and refuses to initialize over existing keys unless `VAULT_ALLOW_REINIT=true` | Vault, `gateway-init` |
| `test-backup-restore.sh` | `backup.sh` reads its inputs from `STARGATE_DATA_DIR` and writes the archive only to `backups/`; the archived `customer-config.sh` and `.env` match the originals | Postgres |
| `test-backup-summary.sh` | `backup.sh` summary, manifest and exit code for a complete archive, a missing `vault-keys.json`, no WireGuard key or CSR, no Vault token (exit 3, `vault_secrets_complete: false`, no per-store list) and a missing `customer-config.sh` (exit 3); Vault secrets listed per store | Postgres, Vault |

## Adding a test

Name it `test-<topic>.sh`, start with `set -euo pipefail`, point `STARGATE_DATA_DIR` at a scratch
directory, and print `PASS` at the end. If it needs containers, check for a name clash first and
remove them in an `EXIT` trap, as the existing Docker tests do. Add a row to the table above.
