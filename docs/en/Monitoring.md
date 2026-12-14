# Monitoring and Logs

Stargate includes built-in monitoring and log collection services that run alongside the application containers.

## Components

| Service | Port | Purpose |
|---------|------|---------|
| node-exporter | `9100` | Host-level metrics (CPU, memory, disk, network) for Prometheus |
| version-collector | - | Collects app versions from `/liveness` endpoints |
| Alloy | `12345` | Docker log collector - ships container logs to Loki |
| Loki | `3100` (internal) | Local log aggregation backend |
| Dozzle | `8190` | Web-based container log viewer (HTTPS, Keycloak SSO; optional) |
| oauth2-proxy | `8190` | OIDC relying party that authenticates Dozzle access (with Dozzle) |
| snmpd | `161/udp` | SNMP v2c, read-only: system, CPU, memory and disks (HIN Gateway VM only; optional) |

---

## Dozzle - Local Log Viewer

Dozzle provides a web-based UI to view real-time logs from all Stargate containers. It is optional and enabled by setting `DOZZLE_ENABLED="true"` in `customer-config.sh`.

Access is protected by **Keycloak**: an `oauth2-proxy` sits in front of Dozzle and requires the same login as the dashboard (the `stargate` realm). Dozzle itself is not exposed directly.

**Access:** open `https://<SERVER_IP>:8190` in a browser and sign in with your HIN Gateway (Keycloak) credentials.

!!! note
    Port `8190` (HTTPS) must be reachable from your network. If you restrict access by IP or firewall, allow `8190/tcp` as you do for the dashboard and Keycloak.

Logs are organized by service. By selecting a specific service, you can view its corresponding log entries and details.

![Dozzle overview](./assets/dozzle-overview.png)

---

## Grafana Alloy - Log Forwarding

Grafana Alloy collects logs from all Stargate application containers and writes them to the local Loki instance. Optionally, logs can also be forwarded to a remote Loki-compatible endpoint for centralized monitoring.

### How it works

1. Alloy discovers Stargate containers via the Docker socket
2. Logs are always written to the **local Loki** instance (used by the dashboard for log export)
3. If a remote Loki URL is configured, logs are **additionally forwarded** to that endpoint

### Configuring remote log forwarding

From the HIN Gateway dashboard, navigate to the **Settings** page. Under the **Grafana Alloy** section, enter the Loki push URL of your remote log collection server:

![Alloy settings](./assets/alloy-settings.png)

The URL should follow the standard Loki push API format:

```plain
https://logs.example.com/loki/api/v1/push
```

Leave the field blank to disable remote log forwarding.

!!! note
    Changes take effect within 1 minute (Alloy polls the dashboard configuration on that interval). No container restart is required.

### Requirements on the remote side

Your remote Loki endpoint must be reachable from the Stargate server over HTTPS (port 443). If you use IP-based allowlisting on your ingress, add the Stargate server's public IP.

---

## Prometheus Metrics

Stargate exposes Prometheus-compatible metrics endpoints from its application containers. These can be scraped by any Prometheus-compatible server for centralized metrics collection.

### Available endpoints

| Service | Port | Path |
|---------|------|------|
| smimekeys-client | `2113` | `/metrics` |
| irisagent | `2114` | `/metrics` |
| policy | `2115` | `/metrics` |
| mxengine | `2116` | `/metrics` |
| node-exporter | `9100` | `/metrics` |
| APISIX | `9091` | `/apisix/prometheus/metrics` |

### Scrape configuration

Add the Stargate server as a target in your Prometheus configuration. Example for a single instance:

```yaml
scrape_configs:
  - job_name: 'stargate-<name>-smimekeys'
    static_configs:
      - targets: ['<STARGATE_IP>:2113']
        labels:
          environment: 'stargate-<name>'
          service: 'smimekeys-client'
    metrics_path: /metrics

  - job_name: 'stargate-<name>-irisagent'
    static_configs:
      - targets: ['<STARGATE_IP>:2114']
        labels:
          environment: 'stargate-<name>'
          service: 'irisagent'
    metrics_path: /metrics

  - job_name: 'stargate-<name>-policy'
    static_configs:
      - targets: ['<STARGATE_IP>:2115']
        labels:
          environment: 'stargate-<name>'
          service: 'policy'
    metrics_path: /metrics

  - job_name: 'stargate-<name>-mxengine'
    static_configs:
      - targets: ['<STARGATE_IP>:2116']
        labels:
          environment: 'stargate-<name>'
          service: 'mxengine'
    metrics_path: /metrics

  - job_name: 'stargate-<name>-node'
    static_configs:
      - targets: ['<STARGATE_IP>:9100']
        labels:
          environment: 'stargate-<name>'
          service: 'node-exporter'
    metrics_path: /metrics
```

Replace `<STARGATE_IP>` with the server's public or private IP and `<name>` with a deployment identifier (e.g., `prod`, `customer-name`).

!!! tip
    The `environment` and `service` labels enable filtering in Grafana dashboards across multiple Stargate instances.

### Firewall requirements

The metrics ports (`2113`-`2116`, `9091`, `9100`) carry no authentication. Restrict them so they are reachable **only** from your Prometheus server, and never from the internet.

If you allow access by IP, add your monitoring server's IP and nothing else.

---

## Node Exporter

The node-exporter service exposes standard host-level metrics (CPU, memory, disk I/O, network) on port **9100**. It also includes a textfile collector that exposes custom metrics from the version-collector sidecar (application version information).

---

## SNMP

The HIN Gateway VM can answer SNMP queries from your monitoring system (for example PRTG, Zabbix, Checkmk or LibreNMS). SNMP is off by default.

- SNMP v2c, read-only, on UDP port `161` (IPv4 only)
- Only the monitoring servers you list can query it, and only with your community string
- It reports system information, CPU, memory and the usage of both disks. Network interfaces are not included

!!! note
    These settings work only on the HIN Gateway VM image. On a server where you installed HIN Gateway with Docker yourself, they have no effect: install and configure `net-snmp` on the host instead.

### Settings

The SNMP settings are in `/var/data/vereign/customer-config.sh`:

| Setting | Description |
|---------|-------------|
| `SNMP_ENABLED` | `"true"` turns SNMP on, `"false"` (the default) turns it off |
| `SNMP_COMMUNITY` | Required. 8 to 64 characters from `A-Z`, `a-z`, `0-9` and `. _ ~ -`. Treat it like a password: SNMP v2c sends it unencrypted |
| `SNMP_ALLOWED_SOURCES` | Required. IPv4 addresses or networks of your monitoring servers, separated by spaces. Write a network as its network address (`10.0.1.0/24`, not `10.0.1.5/24`). `0.0.0.0` and `/0` are not accepted |
| `SNMP_LOCATION` | Optional. Reported as `sysLocation` |
| `SNMP_CONTACT` | Optional. Reported as `sysContact` |

`SNMP_LOCATION` and `SNMP_CONTACT` can have up to 255 characters, but not `"`, `` ` ``, `$` or `\`.

### Enable SNMP

1. Connect to the HIN Gateway VM over SSH.
2. Open `/var/data/vereign/customer-config.sh` and set the SNMP settings, for example:

    ```bash
    SNMP_ENABLED="true"
    SNMP_COMMUNITY="Mon1tor-Example-2026"
    SNMP_ALLOWED_SOURCES="10.0.0.5 10.0.1.0/24"
    SNMP_LOCATION="Server room, Bern"
    SNMP_CONTACT="it@example.com"
    ```

3. Apply the settings:

    ```bash
    sudo systemctl restart stargate
    ```

    This restarts all HIN Gateway services and takes a few minutes. Sending mail servers retry, so no mail is lost.

4. In your network firewall, allow UDP port `161` to the HIN Gateway VM only from your monitoring servers.

If a setting is invalid, SNMP stays off and the rest of the HIN Gateway starts normally. To see why, run:

```bash
sudo journalctl -u stargate -b | grep -i snmp
```

### Check that it works

Run these commands on your monitoring server (they need the `net-snmp` tools). Replace `<community>` with your community string and `<GATEWAY_IP>` with the address of the HIN Gateway VM:

```bash
snmpget -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.2.1.1.5.0 1.3.6.1.2.1.1.3.0
snmpwalk -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.4.1.2021.9.1.2
```

The first command returns the host name and the uptime. The second lists the two monitored disks, `/var` and `/var/data`.

If there is no answer (timeout):

- The HIN Gateway does not answer a wrong community string or an address that is not in `SNMP_ALLOWED_SOURCES`. If there is NAT between the monitoring server and the HIN Gateway, list the address after NAT.
- Check that your firewall allows UDP port `161`.
- On the HIN Gateway VM, check that `systemctl is-active snmpd` shows `active`, and look for SNMP messages with the `journalctl` command above. Errors in the SNMP service itself are shown by `sudo journalctl -u snmpd`.

### Turn SNMP off

Set `SNMP_ENABLED="false"` in `/var/data/vereign/customer-config.sh` and run `sudo systemctl restart stargate`.

### Values for your monitoring system

| What | Object | OID | Notes |
|------|--------|-----|-------|
| Host name | `sysName.0` | `.1.3.6.1.2.1.1.5.0` | |
| Uptime | `sysUpTime.0` | `.1.3.6.1.2.1.1.3.0` | Time since the SNMP service started, in hundredths of a second |
| Location | `sysLocation.0` | `.1.3.6.1.2.1.1.6.0` | From `SNMP_LOCATION` |
| Contact | `sysContact.0` | `.1.3.6.1.2.1.1.4.0` | From `SNMP_CONTACT` |
| CPU load per core | `hrProcessorLoad` | `.1.3.6.1.2.1.25.3.3.1.2` | Percent, average over the last minute, one row per core |
| Load average | `laLoad` | `.1.3.6.1.4.1.2021.10.1.3` | Rows `.1`, `.2` and `.3`: 1, 5 and 15 minutes |
| Total memory | `memTotalReal.0` | `.1.3.6.1.4.1.2021.4.5.0` | kB |
| Available memory | `memAvailReal.0` | `.1.3.6.1.4.1.2021.4.6.0` | kB. Use this for memory alerts |
| Disk | `dskPath` | `.1.3.6.1.4.1.2021.9.1.2` | `/var` (OS disk) and `/var/data` (data disk) |
| Disk usage | `dskPercent` | `.1.3.6.1.4.1.2021.9.1.9` | Percent. Use this for disk alerts |
| Disk size | `dskTotal` | `.1.3.6.1.4.1.2021.9.1.6` | kB. For disks over 2 TB, use `dskTotalHigh` and `dskTotalLow` (`.9.1.12` and `.9.1.11`) |
| Free disk space | `dskAvail` | `.1.3.6.1.4.1.2021.9.1.7` | kB. For disks over 2 TB, use `dskAvailHigh` and `dskAvailLow` (`.9.1.14` and `.9.1.13`) |

!!! note "Disks and memory in auto-discovered sensors"
    Many monitoring systems also read the HOST-RESOURCES storage table (`hrStorageTable`, `.1.3.6.1.2.1.25.2.3`) on their own. On the HIN Gateway VM, this table lists the OS disk several times (`/var`, `/etc`, `/sysroot`, `/boot` and others are views of the same disk) and some small in-memory filesystems (`/run`, `/tmp`, `/dev/shm`). `/run/user/...` appears only while someone is logged in. In the same table, "Physical memory" counts the file cache as used, so it is usually close to 100 %. For alerts, use `dskPercent` and `memAvailReal` from the table above.

!!! tip
    Changing the SNMP settings restarts the SNMP service, which resets `sysUpTime`. Some monitoring systems report that as a reboot. Restarting the HIN Gateway without SNMP changes does not restart the SNMP service.

---

## Summary of exposed ports

| Port | Service | Protocol | Purpose |
|------|---------|----------|---------|
| `8190` | Dozzle (via oauth2-proxy) | HTTPS | Authenticated log viewer UI (Keycloak SSO) |
| `9100` | node-exporter | HTTP | Host metrics (Prometheus) |
| `2113` | smimekeys-client | HTTP | App metrics (Prometheus) |
| `2114` | irisagent | HTTP | App metrics (Prometheus) |
| `2115` | policy | HTTP | App metrics (Prometheus) |
| `2116` | mxengine | HTTP | App metrics (Prometheus) |
| `9091` | APISIX | HTTP | Gateway metrics (Prometheus) |
| `161` | snmpd | UDP (SNMP v2c) | Host metrics (SNMP, HIN Gateway VM only; optional) |
