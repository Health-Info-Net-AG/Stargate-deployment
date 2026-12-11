#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_DIR="$(cd "$here/../docker-compose/scripts" && pwd)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export STARGATE_DATA_DIR="$work/data"
export STARGATE_SNMP_DROPIN="$work/50-verimesh.conf"
. "$SCRIPT_DIR/lib/paths.sh"
. "$SCRIPT_DIR/lib/env.sh"
. "$SCRIPT_DIR/lib/snmp.sh"
mkdir -p "$VEREIGN_DIR"

calls="$work/systemctl.log"
active="$work/active"
restart_rc=0
systemctl() {
  echo "$*" >> "$calls"
  case "$1" in
    is-active) [ -f "$active" ] ;;
    restart) [ "$restart_rc" -eq 0 ] && touch "$active"; return "$restart_rc" ;;
    stop) rm -f "$active" ;;
  esac
}

fail() { echo "FAIL: $*"; exit 1; }

config() {
  : > "$CONFIG_FILE"
  local kv
  for kv in "$@"; do
    if [[ "${kv#*=}" == *'"'* ]]; then
      printf "%s='%s'\n" "${kv%%=*}" "${kv#*=}" >> "$CONFIG_FILE"
    else
      printf '%s="%s"\n' "${kv%%=*}" "${kv#*=}" >> "$CONFIG_FILE"
    fi
  done
}

run() {
  : > "$calls"
  rc=0
  apply_snmp_config > "$work/out" 2>&1 || rc=$?
}

called() { grep -qx "$1" "$calls"; }

GOOD=(SNMP_ENABLED=true SNMP_COMMUNITY=Mon1tor-ing SNMP_ALLOWED_SOURCES="10.0.0.5,10.0.1.0/24 192.168.7.9")

config SNMP_ENABLED=false
run
[ "$rc" -eq 0 ] || fail "no drop-in, disabled: rc=$rc"
[ ! -s "$calls" ] || fail "no drop-in, disabled: systemctl was called"
echo "ok: no appliance drop-in and SNMP off does nothing"

config "${GOOD[@]}"
run
[ "$rc" -eq 1 ] || fail "no drop-in, enabled: rc=$rc"
grep -q "only managed on the appliance image" "$work/out" || fail "no drop-in, enabled: no warning"
[ ! -e "$SNMP_COMMUNITY_FILE" ] || fail "no drop-in, enabled: file written"
[ ! -s "$calls" ] || fail "no drop-in, enabled: systemctl was called"
echo "ok: no appliance drop-in and SNMP on only warns"

touch "$STARGATE_SNMP_DROPIN"

run
[ "$rc" -eq 0 ] || fail "valid: rc=$rc $(cat "$work/out")"
expected='rocommunity Mon1tor-ing 10.0.0.5 -V vmhost
rocommunity Mon1tor-ing 10.0.1.0/24 -V vmhost
rocommunity Mon1tor-ing 192.168.7.9 -V vmhost'
[ "$(cat "$SNMP_COMMUNITY_FILE")" = "$expected" ] || fail "valid: content: $(cat "$SNMP_COMMUNITY_FILE")"
[ "$(stat -c %a "$SNMP_COMMUNITY_FILE")" = 600 ] || fail "valid: file mode"
[ "$(stat -c %a "$SNMP_DIR")" = 700 ] || fail "valid: dir mode"
called "restart snmpd" || fail "valid: no restart"
grep -q "Mon1tor-ing" "$work/out" && fail "valid: community printed"
[ -z "$(find "$SNMP_DIR" -name '.community.conf.*')" ] || fail "valid: temp file left"
echo "ok: valid settings write community.conf (0600) and restart snmpd"

run
[ "$rc" -eq 0 ] || fail "unchanged: rc=$rc"
called "restart snmpd" && fail "unchanged: restarted"
[ -z "$(find "$SNMP_DIR" -name '.community.conf.*')" ] || fail "unchanged: temp file left"
echo "ok: unchanged settings do not restart snmpd"

rm -f "$active"
run
called "restart snmpd" || fail "unchanged but stopped: no restart"
echo "ok: unchanged settings restart a stopped snmpd"

config "${GOOD[@]}" "SNMP_LOCATION=Server room 2, Bern" "SNMP_CONTACT=it@example.ch"
run
[ "$rc" -eq 0 ] || fail "location: rc=$rc"
[ "$(head -2 "$SNMP_COMMUNITY_FILE")" = "sysLocation Server room 2, Bern
sysContact it@example.ch" ] || fail "location: $(cat "$SNMP_COMMUNITY_FILE")"
called "restart snmpd" || fail "location: no restart after change"
echo "ok: location and contact are written, a change restarts snmpd"

for bad in "" short public private "has space1" 'semi;colon' "$(printf 'x%.0s' $(seq 65))"; do
  config SNMP_ENABLED=true "SNMP_COMMUNITY=$bad" SNMP_ALLOWED_SOURCES=10.0.0.5
  touch "$active"
  run
  [ "$rc" -eq 1 ] || fail "community '$bad': rc=$rc"
  grep -q "SNMP_COMMUNITY must be" "$work/out" || fail "community '$bad': no message"
  [ ! -e "$SNMP_COMMUNITY_FILE" ] || fail "community '$bad': file kept"
  called "stop snmpd" || fail "community '$bad': snmpd not stopped"
done
echo "ok: invalid communities are refused and SNMP is switched off"

for bad in "" 0.0.0.0 0.0.0.0/0 10.0.0.0/0 10.0.0.0/33 256.1.1.1 010.0.0.1 1.2.3 default nms.example.ch "10.0.0.5 ::1" 10.0.0.5/ 10.0.1.5/24 10.1.0.0/8 192.168.1.129/25 1.2.3.4/1 "10.0.0.5 10.0.1.5/24"; do
  config SNMP_ENABLED=true SNMP_COMMUNITY=Mon1tor-ing "SNMP_ALLOWED_SOURCES=$bad"
  run
  [ "$rc" -eq 1 ] || fail "source '$bad': rc=$rc"
  grep -q "SNMP_ALLOWED_SOURCES" "$work/out" || fail "source '$bad': no message"
  [ ! -e "$SNMP_COMMUNITY_FILE" ] || fail "source '$bad': file written"
done
config SNMP_ENABLED=true SNMP_COMMUNITY=Mon1tor-ing SNMP_ALLOWED_SOURCES=10.0.1.5/24
run
grep -q "network address, e.g. 10.0.1.0/24" "$work/out" || fail "host bits: no network address hint"
for good in 10.0.0.5 0.0.0.1 255.255.255.255 10.0.0.0/8 10.0.0.0/32 10.0.0.5/32 10.0.1.0/24 192.168.1.128/25 128.0.0.0/1 "10.0.0.5, 10.0.0.6"; do
  config SNMP_ENABLED=true SNMP_COMMUNITY=Mon1tor-ing "SNMP_ALLOWED_SOURCES=$good"
  run
  [ "$rc" -eq 0 ] || fail "source '$good': rc=$rc $(cat "$work/out")"
done
echo "ok: sources are checked (IPv4 address or network address, no host bits, no 0.0.0.0, no /0)"

for bad in 'say "hi"' 'cost $5' 'a`b`' 'back\slash' "$(printf 'x%.0s' $(seq 256))" "$(printf 'tab\there')"; do
  config "${GOOD[@]}" "SNMP_LOCATION=$bad"
  run
  [ "$rc" -eq 1 ] || fail "location '$bad': rc=$rc"
  grep -q "SNMP_LOCATION must be" "$work/out" || fail "location '$bad': no message"
done
echo "ok: unsafe location/contact text is refused"

config "${GOOD[@]}"
run
config SNMP_ENABLED=false
run
[ "$rc" -eq 0 ] || fail "disable: rc=$rc"
[ ! -e "$SNMP_COMMUNITY_FILE" ] || fail "disable: file kept"
called "stop snmpd" || fail "disable: snmpd not stopped"
: > "$CONFIG_FILE"
run
[ "$rc" -eq 0 ] || fail "variables absent: rc=$rc"
called "stop snmpd" && fail "variables absent: stop called on an inactive snmpd"
echo "ok: SNMP_ENABLED=false or absent removes the file and stops snmpd"

config "${GOOD[@]}"
restart_rc=1
run
[ "$rc" -eq 1 ] || fail "restart failure: rc=$rc"
grep -q "snmpd did not start" "$work/out" || fail "restart failure: no message"
echo "ok: a failing snmpd start is reported"

echo "PASS"
