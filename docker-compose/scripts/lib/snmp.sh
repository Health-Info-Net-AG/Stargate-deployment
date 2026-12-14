#!/bin/bash

SNMP_UNIT_DROPIN="${STARGATE_SNMP_DROPIN:-/usr/lib/systemd/system/snmpd.service.d/50-verimesh.conf}"

snmp_valid_community() {
  [[ "$1" =~ ^[A-Za-z0-9._~-]{8,64}$ ]]
}

snmp_valid_source() {
  local re='^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})(/([1-9][0-9]?))?$'
  [[ "$1" =~ $re ]] || return 1
  local o1="${BASH_REMATCH[1]}" o2="${BASH_REMATCH[2]}" o3="${BASH_REMATCH[3]}" o4="${BASH_REMATCH[4]}" prefix="${BASH_REMATCH[6]}" o
  for o in "$o1" "$o2" "$o3" "$o4"; do
    [ "$o" -le 255 ] || return 1
  done
  [ "$o1.$o2.$o3.$o4" != "0.0.0.0" ] || return 1
  [ -z "$prefix" ] && return 0
  [ "$prefix" -le 32 ] || return 1
  local ip=$(( (o1 << 24) | (o2 << 16) | (o3 << 8) | o4 ))
  local mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
  [ $(( ip & ~mask & 0xFFFFFFFF )) -eq 0 ]
}

snmp_valid_text() {
  local re='^[^[:cntrl:]"`$\\]*$'
  [ "${#1}" -le 255 ] && [[ "$1" =~ $re ]]
}

snmp_render_config() {
  local community="$1" location="$2" contact="$3" src
  shift 3
  if [ -n "$location" ]; then
    printf 'sysLocation %s\n' "$location"
  fi
  if [ -n "$contact" ]; then
    printf 'sysContact %s\n' "$contact"
  fi
  for src in "$@"; do
    printf 'rocommunity %s %s -V vmhost\n' "$community" "$src"
  done
}

snmp_disable() {
  rm -f "$SNMP_COMMUNITY_FILE"
  if systemctl is-active --quiet snmpd 2>/dev/null; then
    if systemctl stop snmpd; then
      echo "SNMP disabled: snmpd stopped."
    else
      echo "WARNING: could not stop snmpd." >&2
      return 1
    fi
  fi
  return 0
}

apply_snmp_config() {
  local enabled community sources location contact src tmp
  local -a list=() errors=()
  enabled="$(read_env_var SNMP_ENABLED "$CONFIG_FILE")"

  if [ ! -f "$SNMP_UNIT_DROPIN" ]; then
    if [ "$enabled" = "true" ]; then
      echo "WARNING: SNMP_ENABLED is true, but SNMP is only managed on the appliance image." >&2
      echo "  On this host, install and configure net-snmp yourself." >&2
      return 1
    fi
    return 0
  fi

  if [ "$enabled" != "true" ]; then
    snmp_disable
    return
  fi

  community="$(read_env_var SNMP_COMMUNITY "$CONFIG_FILE")"
  sources="$(read_env_var SNMP_ALLOWED_SOURCES "$CONFIG_FILE")"
  location="$(read_env_var SNMP_LOCATION "$CONFIG_FILE")"
  contact="$(read_env_var SNMP_CONTACT "$CONFIG_FILE")"

  if ! snmp_valid_community "$community"; then
    errors+=("SNMP_COMMUNITY must be 8-64 characters from A-Z a-z 0-9 . _ ~ -")
  fi
  read -r -a list <<< "${sources//,/ }"
  if [ "${#list[@]}" -eq 0 ]; then
    errors+=("SNMP_ALLOWED_SOURCES is empty; set the IPv4 address(es) of the monitoring server")
  fi
  for src in "${list[@]}"; do
    if ! snmp_valid_source "$src"; then
      errors+=("SNMP_ALLOWED_SOURCES: '$src' is not an IPv4 address or network (write a network as its network address, e.g. 10.0.1.0/24 instead of 10.0.1.5/24; 0.0.0.0 and /0 are not allowed)")
    fi
  done
  if ! snmp_valid_text "$location"; then
    errors+=("SNMP_LOCATION must be at most 255 characters, without quotes, \$, \` or \\")
  fi
  if ! snmp_valid_text "$contact"; then
    errors+=("SNMP_CONTACT must be at most 255 characters, without quotes, \$, \` or \\")
  fi

  if [ "${#errors[@]}" -gt 0 ]; then
    echo "WARNING: SNMP settings in $CONFIG_FILE are invalid; SNMP stays off:" >&2
    printf '  - %s\n' "${errors[@]}" >&2
    snmp_disable || true
    return 1
  fi

  if ! mkdir -p "$SNMP_DIR" || ! chmod 700 "$SNMP_DIR" || ! tmp="$(mktemp "$SNMP_DIR/.community.conf.XXXXXX")"; then
    echo "WARNING: could not write to $SNMP_DIR; SNMP settings not applied." >&2
    return 1
  fi
  if ! snmp_render_config "$community" "$location" "$contact" "${list[@]}" > "$tmp" || ! chmod 600 "$tmp"; then
    rm -f "$tmp"
    echo "WARNING: could not write $tmp; SNMP settings not applied." >&2
    return 1
  fi

  if [ -f "$SNMP_COMMUNITY_FILE" ] && cmp -s "$tmp" "$SNMP_COMMUNITY_FILE" && systemctl is-active --quiet snmpd 2>/dev/null; then
    rm -f "$tmp"
    echo "SNMP: settings unchanged, snmpd running."
    return 0
  fi

  mv -f "$tmp" "$SNMP_COMMUNITY_FILE"
  if ! systemctl restart snmpd || ! systemctl is-active --quiet snmpd; then
    echo "WARNING: snmpd did not start. Check: journalctl -u snmpd" >&2
    return 1
  fi
  echo "SNMP enabled: read-only v2c on UDP 161 for ${list[*]}"
}
