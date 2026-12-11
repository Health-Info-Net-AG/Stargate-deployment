#!/bin/bash
# ==============================================================================
# Stargate Customer Configuration - TEMPLATE
# ==============================================================================
# Copy this file to customer-config.sh and fill in your values:
#   cp customer-config-prod.example.sh customer-config.sh
#
# IMPORTANT: Replace ALL placeholder values below with your actual configuration!
# ==============================================================================

# ==============================================================================
# REQUIRED: Server Network Configuration
# ==============================================================================

# Static IP address of this VM/server.
# This is the single network identity for the deployment - used to derive:
#   - WireGuard local IP (unique tunnel address)
#   - MXEngine address
#   - Keycloak and Dashboard public URLs
# Can be a private IP if the VM is behind NAT. Auto-detected if left empty.
SERVER_STATIC_IP=""

# ==============================================================================
# REQUIRED: Customer Identification
# ==============================================================================

# Customer/Organization name (used for identification and logging)
CUSTOMER_NAME="Production"

# Deployment name (used for log labels and identification)
DEPLOYMENT_NAME="stargate"

# ==============================================================================
# OPTIONAL: MXEngine public address
# ==============================================================================

# MXEngine public address (for seal strategy callbacks)
# Defaults to http://localhost:8084 if left empty.
# Override only if behind a reverse proxy or using a custom hostname.
MXENGINE_PUBLIC_ADDRESS=""

# ==============================================================================
# REQUIRED: S/MIME Certificate Configuration
# ==============================================================================

# CA IRIS AGENT domain for certificate issuance via WireGuard tunnel
CERT_CA_IRISAGENT_DOMAIN="hin"

# ==============================================================================
# Vault Configuration
# ==============================================================================
# Nothing to set here. Each service gets its own token, provisioned by
# init-vault.sh into secrets/service-tokens.env and synced to .env.

# ==============================================================================
# OPTIONAL: Database Configuration
# ==============================================================================
# Leave empty to auto-generate secure passwords

POSTGRES_USER=""
POSTGRES_PASSWORD=""

# ==============================================================================
# OPTIONAL: Object Storage Configuration (SeaweedFS)
# ==============================================================================
# Leave empty to auto-generate secure passwords

S3_ACCESS_KEY=""
S3_SECRET_KEY=""
S3_BUCKET_NAME="stargate-bucket"

# ==============================================================================
# OPTIONAL: KERI topology (idagent)
# ==============================================================================
# Local-only by default (empty witnesses / threshold 0 = today's behavior).
#
# KERI_WITNESSES: a JSON ARRAY of the pool's OOBI objects, SINGLE-quoted so the inner
# double-quotes survive in .env. Each element is a FULL OOBI object {eid, scheme, url}
# - not a bare URL. `scheme` must match the scheme the witness advertises in its
# /loc/scheme reply: idagent looks the OOBI up by the (eid, scheme) pair, so an entry
# whose scheme differs from the witness's own resolves to "No oobi" and inception fails.
# KERI_WITNESS_THRESHOLD: receipts required at inception; must be <= the number of
# witnesses. IMPORTANT: with threshold > 0 the pool MUST be reachable before idagent's
# FIRST start, or inception fails without receipts and the container will not come up.
#
# LEAVE BOTH EMPTY unless this site needs a topology of its own. Empty means "use the
# default pinned in docker-compose.yml", which is the shared HIN production pool at
# threshold 2 - so an ordinary appliance needs no entry here at all. Pinning a copy of
# today's pool into this file would freeze it: the site would keep these witnesses for
# good and never pick up a pool change shipped in a later image.
#
# Set them ONLY to depart from that default - '[]' with threshold "0" for a local-only
# deployment with no witnesses, or an explicit array for a different pool, e.g.:
#   KERI_WITNESSES='[{"eid":"BMGbBCw5I-zLanhgJdRXQ-EU4G61P7M8jTpFrstK5ArZ","scheme":"https","url":"https://witness-1.verify-mail.hin-infra.ch/"}]'
#   KERI_WITNESS_THRESHOLD="1"
KERI_WITNESSES=''
KERI_WITNESS_THRESHOLD=""
#
# KERI_WATCHER_OOBI: a SINGLE watcher OOBI object (one {eid, scheme, url}, NOT an
# array), SINGLE-quoted. Only needed to verify OTHER orgs' anchors - enable the
# per-deployment watcher via `--profile keri-watcher`; leave empty otherwise.
# Example: KERI_WATCHER_OOBI='{"eid":"BF2t...","scheme":"http","url":"http://watcher-host:3235/"}'
KERI_WATCHER_OOBI=''

# ==============================================================================
# OPTIONAL: Advanced Mail Configuration
# ==============================================================================

# Sealer MX domain for outbound seal delivery
OUTBOUND_SEALER_MX_DOMAIN="hin"

# SMTP host for outbound delivery (default: stalwart)
# Override only if using an external MTA
OUTBOUND_SMTP_HOST=""
# External SMTP port for outbound delivery (default: 10026)
OUTBOUND_SMTP_PORT=""

# ==============================================================================
# OPTIONAL: Policy Sync Configuration
# ==============================================================================
# policy-sync syncs OPA/Rego policies from a Git repository to the database.
# The service runs automatically and syncs at the configured interval.
# Contact Vereign for the policy repository URL and credentials.

POLICY_SYNC_REPO_URL="https://github.com/Health-Info-Net-AG/Stargate-policies.git"
POLICY_SYNC_REPO_USER=""
POLICY_SYNC_REPO_PASS=""
POLICY_SYNC_REPO_BRANCH=""
POLICY_SYNC_REPO_FOLDER=""
POLICY_SYNC_INTERVAL="1h"

# ==============================================================================
# OPTIONAL: Monitoring Configuration
# ==============================================================================

LOKI_URL=""

# ==============================================================================
# OPTIONAL: Keycloak / APISIX / Dashboard Configuration
# ==============================================================================

# Keycloak admin console credentials
KEYCLOAK_ADMIN_USER="admin"
KEYCLOAK_ADMIN_PASSWORD=""  # Auto-generated if empty

# Generate strong random values (e.g. openssl rand -hex 32).
# IMPORTANT: change from defaults before exposing Keycloak to any network.
KEYCLOAK_APISIX_CLIENT_SECRET=""    # Auto-generated if empty
KEYCLOAK_DASHBOARD_CLIENT_SECRET="" # Auto-generated if empty
KEYCLOAK_DOZZLE_CLIENT_SECRET=""    # Auto-generated if empty (Dozzle login via oauth2-proxy)
KEYCLOAK_SYNC_CLIENT_SECRET=""      # Auto-generated if empty (stargate-sync, keeps Keycloak redirect URIs in line with the server address)
OAUTH2_PROXY_COOKIE_SECRET=""       # Auto-generated if empty (oauth2-proxy session cookie)

# Initial password for the sg-admin gateway login in the "stargate" realm.
# Auto-generated if empty. Set it here to hand a known credential to the customer;
# a generated one is readable on the appliance in this file. Seeded only on a
# realm import, so changing it later has no effect on an existing deployment.
SG_ADMIN_PASSWORD="StargateLogin"

# Public-facing URLs (must be reachable from the end-user's browser)
KEYCLOAK_PUBLIC_URL=""      # Default: https://<SERVER_STATIC_IP>:8180
DASHBOARD_PUBLIC_URL=""     # Default: https://<SERVER_STATIC_IP>
DOZZLE_PUBLIC_URL=""        # Default: https://<SERVER_STATIC_IP>:8190

# Show developer pages in the dashboard UI
DASHBOARD_SHOW_DEV_PAGES="false"

# Root instance URL (the central APISIX gateway that this instance connects to)
DASHBOARD_ROOT_URL="https://apisix.verify-mail.hin-infra.ch"
# Root domain (used for cross-instance service discovery)
DASHBOARD_ROOT_DOMAIN="hin"

# ==============================================================================
# OPTIONAL: Stalwart MTA Configuration
# ==============================================================================
# Stalwart is the mail transfer agent (replaces postfixconf).
# Credentials are auto-generated if left empty.

# Recovery admin password (used for initial setup and CLI access)
STALWART_ADMIN_PASSWORD=""  # Auto-generated if empty

# Password for mtaconf's internal admin account (used to authenticate
# against the Stalwart management API). Auto-generated if empty.
# The account's username/domain are hardcoded synthetic values inside
# provision.sh and intentionally not exposed here. The operator's real
# mail hostname is set later via the dashboard form (mtaconf overwrites
# SystemSettings.defaultHostname on apply).
MTACONF_SVC_PASSWORD=""  # Auto-generated if empty

# ==============================================================================
# OPTIONAL: Dozzle - Real-time Log Viewer
# ==============================================================================
# Dozzle provides a web UI to view live logs from all Stargate containers.
# When enabled it is published at DOZZLE_PUBLIC_URL (default
# https://<SERVER_STATIC_IP>:8190) behind oauth2-proxy, which authenticates
# against the same Keycloak realm as the dashboard. Log in with any user from
# the "stargate" realm (e.g. sg-admin) - there are no separate Dozzle credentials.
# Set to "true" to enable, "false" to disable.

DOZZLE_ENABLED="true"

# ==============================================================================
# OPTIONAL: SNMP Monitoring (appliance image only)
# ==============================================================================
# Read-only SNMP v2c on UDP 161 (IPv4) with system information, CPU, RAM and
# the disk usage of /var (OS disk) and /var/data (Data Disk).
# Apply changes with: systemctl restart stargate
# Allow UDP 161 in your firewall only from the monitoring server.

# SNMP monitoring (VM appliance only): "true" enables it. Apply with: systemctl restart stargate
SNMP_ENABLED="false"

# SNMP community string: 8-64 characters from A-Z a-z 0-9 . _ ~ -
SNMP_COMMUNITY=""

# SNMP: IPv4 addresses or networks of the monitoring server, e.g. "10.0.0.5 10.0.1.0/24". Allow UDP 161 only from them
SNMP_ALLOWED_SOURCES=""

# SNMP sysLocation (optional)
SNMP_LOCATION=""

# SNMP sysContact (optional)
SNMP_CONTACT=""

# ==============================================================================
# REQUIRED: WireGuard Configuration
# ==============================================================================
# Local WireGuard settings for this IRIS AGENT instance.
# Contact Vereign to get your assigned WireGuard IP address.

# WireGuard private key (optional - auto-generated if empty, then saved back here)
# After first install, this will be populated automatically so the key persists
# across VM recreations. KEEP THIS FILE BACKED UP!
# The public key will be printed during install — share it with the HIN team
# so they can register your instance as a peer.
WG_PRIVATE_KEY=""

# WireGuard local IP — auto-derived from SERVER_STATIC_IP if left empty.
# Override only if you need a different tunnel address.
WG_LOCAL_IP=""

# WireGuard interface port (default: 19818)
WG_INTERFACE_PORT="19818"

# WireGuard transport mode: "tcp" (default) or "udp"
# Set to "udp" only if TCP tunneling causes issues
WG_TRANSPORT_MODE=""

# ==============================================================================
# END OF CONFIGURATION
# ==============================================================================
