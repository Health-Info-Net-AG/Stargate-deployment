# Stargate Deployment Information

--8<-- "docs/assets/Translation_notice.md"

![Logo](assets/stargate_visual.png)

[What is Stargate?](https://www.hin.ch/de/services/hin-mail/hin-gateway.cfm){ .md-button style="position:relative;left:50%;transform:translate(-50%,0%);" }

## Pre-Requisites

![Responsibility Customer](https://img.shields.io/badge/Responsibility-Customer-success)

Please ensure that all necessary preparatory steps have been completed before the HIN Gateway migration or new installation activities begin.

The following items must be available or confirmed before the installation:

- **Credentials will be delivered to you by HIN**
    - VM credential
    - Keycloak credential
    - Activation code

- **Export of private key(s)**

!!! info
    Export of private keys is only for customers moving from existing MGW to a new HIN Gateway

    - If you are working on a Windows machine that has access to the Mail Gateway VM via port 22, we can support you during the call in enabling the private key export from the MGW.
    - If you do not have access to such a machine, please contact HIN Support by email or phone (support@hin.ch / 0848 830 740) to help you establish a support connection via System Administration → Support Connection → Connect.

!!! danger "For customers with multiple domains"

    Note: applicable for all multi-domain migration scenarios! 
    
    To reduce the time required to execute the migration, we encourage customers to complete the following steps before the planned migration date and session: 
    
    * Export the private key for each domain.
    * Identify and document the incoming and outgoing mail flow for each domain.
    
    Please contact HIN Support to obtain the unlock code required to export the private keys.
    

- **Download latest** version of [VM image](vm/VM-Catalog.md)
- **Firewall** requirements for WireGuard.
  Configure the WireGuard port 19818 (TCP/UDP) in your firewall:
    - Incoming and outgoing traffic
    - Allow traffic: any-to-HIN Gateway and HIN Gateway-to-any
- **DHCP access** should be available. For more information see "Installation Guidelines".

- **Backup requirements** - see "Annex 1 - Backing up and restoring the appliance settings".

!!! info
    Backup requirements is only for customers moving from existing MGW to a new HIN Gateway

- Confirmation that the existing MGW will **not** be deleted until acceptance has been completed.

!!! info
    Keeping the existing MGW available till acceptance report have been completed is only for customers moving from existing MGW to a new HIN Gateway

- Access to DNS, mail server connectors, transport rules, and relay settings.

## Deployment Information

### Installation Options

- VM image installation:
    - [Azure VM image installation](vm/Azure-image-install.md)
    - [Windows 11 Pro (Hyper-V) image installation](vm/Windows11pro-image-install.md)
    - [VMware image installation](vm/VMware-image-install.md)
    - [Proxmox image installation](vm/Proxmox-image-install.md)
    - [Cloudscale.ch image installation](vm/Cloudscale-image-install.md)

!!! warning "Second disk required: the Data Disk"
    The appliance uses **two disks**: the OS disk from the image, and a separate **Data Disk** that holds all configuration, secrets, mail, and databases. Keeping them apart lets an image upgrade replace the OS without touching your data.

    The **VMware OVA already includes** this disk. On every other platform (Proxmox, Hyper-V, Azure, Cloudscale) the image is a single OS disk, so you must **attach a second, blank disk of at least 30 GB before the first boot**.

    Do not format or partition it yourself. On first boot the appliance formats the blank disk (label `VEREIGN-DATA`) and mounts it at `/var/data`. Without it, the first boot fails its health check and rolls back.

!!! tip "🖨️"
    You can get this documentation printed or saved as PDF, please visit our [Print page view](print_page).

### Exchange Integration

- [Exchange integration](Exchange-integration.md) - Configure Microsoft Exchange (Online and On-Premises) connectors and transport rules to route mail through Stargate

### Server Requirements

|   | Minimum | Recommended |
| :--- | :-----: | :---------: |
| CPU, Cores | 4 | 6 |
| RAM, GB | 8 | 12 |
| SSD, GB | 60 | 60 |

#### Common Requirements

- **Root access**: Must be run as root or with `sudo`
- Supported distributions:
    - RHEL 8, 9 and 10 compatible distributions such as Alma Linux, Rocky Linux, CentOS Stream
    - Ubuntu 22 and 24
    - Debian 11, 12 and 13
- **Real IPv4 address**
- **Valid DNS records**. Your domain must have:
    - MX records pointing to your mail servers
    - SPF record defining allowed sending networks
    - Server must be able to resolve DNS (MX, SPF, A records)
    - Used for mail routing and SPF-based network allowlisting

#### Inbound Network Access (firewall must allow)

| Port | Protocol | Purpose |
| :--- | :------: | :------ |
| `25` | TCP | SMTP - receiving mail from external servers or from an MTA installed in front of the HIN Gateway. |
| `19818` | UDP+TCP | WireGuard - encrypted tunnel for agent-to-agent communication. Read our [Security Assessment WireGuard](https://www.hin.ch/files/pdf1/wireguard-tunnel-en.pdf) |

#### Inbound VM Access (your administrative machine to the HIN Gateway VM)

!!! info
    These firewall rules should be applied only between your administrative machine and the HIN Gateway VM. There is no need to expose these ports to the Internet.

| Port | Protocol | Purpose |
| :--- | :------: | :------ |
| `80` | TCP | Redirects HTTP traffic to HTTPS |
| `443` | TCP | Used to manage the HIN Gateway through the web dashboard |
| `8180` | TCP | Used by Keycloak to authenticate users for the HIN Gateway dashboard |
| `8190` | TCP | Optional. Required for troubleshooting and viewing logs |
| `161` | UDP | Optional. SNMP monitoring; allow it only from your monitoring servers, see [SNMP](Monitoring.md#snmp) |
| `22` | TCP | Optional. Required for troubleshooting and modifying configuration |

#### Outbound Network Access (server must reach)

| Destination | Port | Protocol | Purpose |
| :---------- | :--: | :------: | :------ |
| `registry-1.docker.io`, `auth.docker.io`, `production.cloudflare.docker.com` | `443` | TCP | Docker Hub image registry |
| `quay.io` | `443` | TCP | Container registry (Keycloak, oauth2-proxy) |
| `github.com` | `443` | TCP | Policy repository (policy-sync) |
| `release-assets.githubusercontent.com`, `objects.githubusercontent.com` | `443` | TCP | GitHub release downloads (`github.com` redirects here): Stalwart web admin bundle and spam-filter rules. Allow by hostname, the IP addresses change. If blocked, Stalwart waits 60 s for the download on every start and the Gateway may fail to start. |
| `database.clamav.net` | `443` | TCP | ClamAV virus signature updates. Allow by hostname, the IP addresses change (Cloudflare). If blocked, ClamAV has no signature database and all mail through the Gateway is deferred (`451 4.3.5`). |
| Your own Loki endpoint (e.g. loki.example.com) | `443` | TCP | Optional. Only needed if you provide your own Loki instance the stack should ship logs to (Alloy → Loki) |
| Update Server of alpine, almalinux etc. | `80,443` | TCP | Various Update servers - https://hub.docker.com/ |
| Destination mail servers | `25` | TCP | Outbound mail delivery via MX lookup, or delivery to the next MTA configured as the outbound server. |
| Standard DNS queries and responses | `53` | UDP + TCP | DNS resolve |
| `ntp.metas.ch` (default NTP server) | `123` | UDP | NTP synchronizes the clocks of computers, servers, network devices, and virtual machines with accurate time sources |
| WireGuard peers (HIN network) | `19818` | UDP+TCP | WireGuard - encrypted tunnel for agent-to-agent communication <br> <details class="note"><summary>HIN Gateway Central Server</p></summary><p>Currently, HIN Gateway Central uses the following IPv4 address: `185.98.123.16`. Under unlikely circumstances, it could use any of the IP addresses listed in the [Cloudscale ASN](https://www.ip2location.com/as59414).</p></details> |
| `witness-{1,2,3}.verify-mail.hin-infra.ch` | `443` | TCP | HIN KERI witness pool - required for agent identity verification (idagent / watcher) |
| `app.hin.ch` | `443` | TCP | HIN member / mail-domain list (mxengine) |
| `apisix.verify-mail.hin-infra.ch` | `443` | TCP | HIN gateway registration during onboarding (dashboard) |

!!! note "Using your own NTP server"

    The appliance is preconfigured to use `ntp.metas.ch` (Swiss Federal Institute of Metrology).
    If your network does not permit outbound NTP, configure your own time server instead of
    opening port `123` to the internet - an internal server is fully supported.

    To set your own, create the file below on the appliance and reload. List as many
    servers as you need, one per line:

    ```bash
    sudo tee /var/data/vereign/chrony/ntp.sources <<'EOF'
    pool ntp1.example.local iburst
    pool ntp2.example.local iburst
    EOF
    sudo chronyc reload sources
    chronyc sources -v
    ```

    The file must be named exactly `ntp.sources`. With that name your list replaces the
    default; under any other name it is added to the default instead. Delete the file and
    reload to go back to `ntp.metas.ch`.

    Accurate time is not optional. If the clock drifts, certificate validation, message
    signing and sign-in sessions all begin to fail in ways that are hard to diagnose.

!!! note "Important note regarding operation on Microsoft Azure"
    **Operation on Microsoft Azure**
    For the SMTP relay connection between the HIN Gateway and Exchange Online, outgoing data traffic via TCP port 25 must be permitted.

    Microsoft Azure blocks outbound connections via port 25 for most subscription models. HIN has no control over the availability or activation of this port by Microsoft. Operating the HIN Gateway on Azure is therefore **not a standard supported deployment scenario**. Exceptions apply in particular to [certain Microsoft Enterprise subscriptions](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-network/troubleshoot-outbound-smtp-connectivity). Before installing on Azure, please check whether your subscription permits outbound SMTP traffic via TCP port 25.
    
    If you have any questions regarding the appropriate deployment option, please contact your HIN contact person at an early stage.

??? tip "Firewall note"

    Depending on your firewall or NAT configuration, you may need to explicitly allow traffic for the required ports. Refer to your firewall and NAT documentation for details.

    The VM must be able to **accept incoming** connections on the required service ports and **send responses back** to the requester. With a stateful firewall (such as `iptables` using `conntrack`), return traffic is automatically allowed by the `ESTABLISHED,RELATED` rules.

    Example `iptables` configuration:

    ```bash
    # Allow return traffic for established connections
    iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

    # Allow inbound TCP connections to the open ports
    iptables -A INPUT -p tcp -m multiport --dports 25,19818 -j ACCEPT

    # Allow outbound TCP connections to the open ports
    iptables -A OUTPUT -p tcp -m multiport --dports 25,19818 -j ACCEPT

    # Allow inbound UDP port 19818 for Wireguard
    iptables -A INPUT -p udp --dport 19818 -j ACCEPT

    # Allow outbound UDP port 19818 for Wireguard
    iptables -A OUTPUT -p udp --dport 19818 -j ACCEPT

    # Additional Services that VM shall be able to reach
    # DNS
    iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
    iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

    # NTP
    iptables -A OUTPUT -p udp --dport 123 -j ACCEPT

    # HTTP
    iptables -A OUTPUT -p tcp --dport 80 -j ACCEPT

    # HTTPS
    iptables -A OUTPUT -p tcp --dport 443 -j ACCEPT
    ```

## Recommended Migration Approach by Number of Domains

!!! tip "Customers with 3 Domains or Fewer"
    - HIN recommends migrating all domains at once.
    - HIN will support the customer in successfully migrating the first domain.
    - Once the first domain has been migrated successfully, the customer can migrate the remaining domains independently.
    - This approach keeps the migration simple and avoids the need for a parallel environment.

!!! note "Customers with More Than 3 Domains"
    - HIN recommends setting up a parallel environment alongside the existing MGW.
    - Domains can then be migrated gradually to the new environment.
    - HIN will support the customer in successfully migrating the first domain.
    - After the first successful migration, the customer can decide how and when to move the remaining domains to the new environment.


## Contact us

!!! tip "Support"

    For any questions or issues related to the deployment and operation of the HIN Mail (Stargate) appliance, please contact HIN support.

    Please include relevant information such as the customer name, appliance version, and screenshots/[logs](./Docker-advanced.md#provide-logs-to-support) where applicable, to help us process your request efficiently.

---

[![documentation](https://img.shields.io/github/check-runs/Health-Info-Net-AG/Stargate-deployment/main?nameFilter=Build%20documentation&style=for-the-badge&label=Documentation%20Build)](https://github.com/Health-Info-Net-AG/Stargate-deployment/actions/workflows/documentation.yml)
[![commit](https://img.shields.io/endpoint?style=for-the-badge&url=https://health-info-net-ag.github.io/Stargate-deployment/badges/build.json)](https://github.com/Health-Info-Net-AG/Stargate-deployment)
