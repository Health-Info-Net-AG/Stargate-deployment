# Stargate Bereitstellungsanleitung

--8<-- "docs/assets/Translation_notice.md"

![Logo](assets/stargate_visual.png)

[Was ist Stargate?](https://www.hin.ch/de/services/hin-mail/hin-gateway.cfm){ .md-button style="position:relative;left:50%;transform:translate(-50%,0%);" }

## Voraussetzungen

![Responsibility Customer](https://img.shields.io/badge/Responsibility-Customer-success)

Bitte stellen Sie sicher, dass alle notwendigen vorbereitenden Schritte abgeschlossen sind, bevor die Migration oder Neuinstallation des HIN Gateway beginnt.

Die folgenden Punkte müssen vor der Installation verfügbar oder bestätigt sein:

- **Zugangsdaten werden Ihnen von HIN zur Verfügung gestellt**
    - VM-Zugangsdaten
    - Keycloak-Zugangsdaten
    - Aktivierungscode

- **Export des/der privaten Schlüssel(s)**

!!! info
    Der Export privater Schlüssel ist nur für Kunden relevant, die von einem bestehenden MGW zu einem neuen HIN Gateway wechseln

    - Wenn Sie an einem Windows-Rechner arbeiten, der über Port 22 Zugriff auf die Mail Gateway VM hat, können wir Sie während des Calls bei der Aktivierung des Exports des privaten Schlüssels vom MGW unterstützen.
    - Falls Sie keinen Zugriff auf einen solchen Rechner haben, wenden Sie sich bitte per E-Mail oder Telefon an den HIN Support (support@hin.ch / 0848 830 740), um eine Support-Verbindung über System Administration → Support Connection → Connect herzustellen.

!!! danger "Für Kunden mit mehreren Domains"
    Hinweis: gilt für alle Multi-Domain-Migrationsszenarien!

    Um den für die Migration benötigten Zeitaufwand zu reduzieren, empfehlen wir Kunden, die folgenden Schritte bereits vor dem geplanten Migrationstermin und der Sitzung durchzuführen: 
    
    * Exportieren Sie den privaten Schlüssel für jede Domain.
    * Identifizieren und dokumentieren Sie den eingehenden und ausgehenden Mailfluss für jede Domain.
    
    Bitte wenden Sie sich an den HIN Support, um den Freischaltcode zu erhalten, der für den Export der privaten Schlüssel benötigt wird.
    

- **Neueste Version herunterladen** des [VM-Images](vm/VM-Catalog.md)
- **Firewall**-Anforderungen für WireGuard.
  Konfigurieren Sie den WireGuard-Port 19818 (TCP/UDP) in Ihrer Firewall:
    - Eingehender und ausgehender Datenverkehr
    - Datenverkehr zulassen: any-to-HIN Gateway und HIN Gateway-to-any
- **DHCP-Zugriff** sollte verfügbar sein. Weitere Informationen finden Sie in den "Installation Guidelines".

- **Backup-Anforderungen** - siehe "Anhang 1 - Sichern und Wiederherstellen der Appliance-Einstellungen".

!!! info
    Backup-Anforderungen gelten nur für Kunden, die von einem bestehenden MGW zu einem neuen HIN Gateway wechseln

- Bestätigung, dass das bestehende MGW erst nach Abschluss der Abnahme gelöscht wird.

!!! info
    Das Verfügbarhalten des bestehenden MGW bis zum Abschluss des Abnahmeberichts gilt nur für Kunden, die von einem bestehenden MGW zu einem neuen HIN Gateway wechseln

- Zugriff auf DNS, Mail-Server-Connectors, Transportregeln und Relay-Einstellungen.

## Schnellstart

### Installationsoptionen

- VM-Image-Installation:
    - [Azure VM-Image-Installation](vm/Azure-image-install.md)
    - [Windows 11 Pro (Hyper-V) Image-Installation](vm/Windows11pro-image-install.md)
    - [VMware-Image-Installation](vm/VMware-image-install.md)
    - [Proxmox-Image-Installation](vm/Proxmox-image-install.md)
    - [Cloudscale.ch Image-Installation](vm/Cloudscale-image-install.md)

!!! warning "Zweite Festplatte erforderlich: die Data Disk"
    Die Appliance verwendet **zwei Festplatten**: die OS-Festplatte aus dem Image und eine separate **Data Disk**, auf der sämtliche Konfigurationen, Secrets, E-Mails und Datenbanken gespeichert sind. Dank dieser Trennung kann ein Image-Upgrade das Betriebssystem ersetzen, ohne Ihre Daten anzutasten.

    Im **VMware-OVA-Image ist diese Festplatte bereits enthalten**. Auf allen anderen Plattformen (Proxmox, Hyper-V, Azure, Cloudscale) besteht das Image aus einer einzigen OS-Festplatte. Sie müssen deshalb **vor dem ersten Start eine zweite, leere Festplatte mit mindestens 30 GB anhängen**.

    Formatieren oder partitionieren Sie diese Festplatte nicht selbst. Beim ersten Start formatiert die Appliance die leere Festplatte (Label `VEREIGN-DATA`) und bindet sie unter `/var/data` ein. Fehlt sie, schlägt der Health Check beim ersten Start fehl und es erfolgt ein Rollback.

!!! tip "🖨️"
    Sie können diese Dokumentation ausdrucken oder als PDF speichern. Besuchen Sie unsere [Druckseitenansicht](print_page).

### Exchange-Integration

- [Exchange-Integration](Exchange-integration.md) – Konfigurieren Sie Microsoft Exchange (Online und On-Premises)-Connectors und Transportregeln, um E-Mails über Stargate zu leiten

### Server-Anforderungen

| | Minimum | Empfohlen |
| :--- | :-----: | :---------: |
| CPU, Kerne | 4 | 6 |
| RAM, GB | 8 | 12 |
| SSD, GB | 60 | 60 |

#### Allgemeine Anforderungen

- **Root-Zugriff**: Muss als Root oder mit `sudo` ausgeführt werden
- Unterstützte Distributionen:
    - RHEL 8, 9 und 10 kompatible Distributionen wie Alma Linux, Rocky Linux, CentOS Stream
    - Ubuntu 22 und 24
    - Debian 11, 12 und 13
- **Reale IPv4-Adresse**
- **Gültige DNS-Einträge**. Ihre Domain muss Folgendes haben:
    - MX-Einträge, die auf Ihre Mailserver verweisen
    - SPF-Eintrag, der die erlaubten sendenden Netzwerke definiert
    - Der Server muss in der Lage sein, DNS aufzulösen (MX, SPF, A-Einträge)
    - Wird für das Mail-Routing und die SPF-basierte Netzwerk-Allowlist verwendet

#### Eingehender Netzwerkzugriff (Firewall muss erlauben)

| Port | Protokoll | Zweck |
| :--- | :-------: | :---- |
| `25` | TCP | SMTP - Empfangen von E-Mails von externen Servern oder von einem MTA, der dem HIN Gateway vorgelagert ist. |
| `19818` | UDP+TCP | WireGuard – Verschlüsselter Tunnel für die Agent-zu-Agent-Kommunikation. Lesen Sie unser [Sicherheitsgutachten zu WireGuard](https://www.hin.ch/files/pdf1/wireguard-tunnel-en.pdf) |

#### Eingehender VM-Zugriff (von Ihrem Administrationsrechner zur HIN Gateway VM)

!!! info
    Diese Firewall-Regeln sollten nur zwischen Ihrem Administrationsrechner und der HIN Gateway VM angewendet werden. Es ist nicht erforderlich, diese Ports für das Internet freizugeben.

| Port | Protokoll | Zweck |
| :--- | :-------: | :---- |
| `80` | TCP | Leitet HTTP-Datenverkehr auf HTTPS um |
| `443` | TCP | Dient zur Verwaltung des HIN Gateway über das Web-Dashboard |
| `8180` | TCP | Wird von Keycloak zur Authentifizierung von Benutzern für das HIN Gateway Dashboard verwendet |
| `8190` | TCP | Optional. Erforderlich für die Fehlerbehebung und das Anzeigen von Protokollen |
| `161` | UDP | Optional. SNMP-Überwachung; nur von Ihren Überwachungsservern erlauben, siehe [SNMP](Monitoring.md#snmp) |
| `22` | TCP | Optional. Erforderlich für die Fehlerbehebung und das Ändern der Konfiguration |

#### Ausgehender Netzwerkzugriff (Server muss erreichen können)

| Ziel | Port | Protokoll | Zweck |
| :--- | :--: | :-------: | :---- |
| `registry-1.docker.io`, `auth.docker.io`, `production.cloudflare.docker.com` | `443` | TCP | Docker-Hub-Image-Registry |
| `quay.io` | `443` | TCP | Container-Registry (Keycloak, oauth2-proxy) |
| `github.com` | `443` | TCP | Richtlinien-Repository (policy-sync) |
| `release-assets.githubusercontent.com`, `objects.githubusercontent.com` | `443` | TCP | GitHub-Release-Downloads (`github.com` leitet hierhin weiter): Stalwart-Web-Admin-Paket und Spamfilter-Regeln. Freigabe per Hostname, die IP-Adressen wechseln. Ist der Zugriff gesperrt, wartet Stalwart bei jedem Start 60 s auf den Download und der Start des Gateways kann fehlschlagen. |
| `database.clamav.net` | `443` | TCP | ClamAV-Virensignatur-Updates. Freigabe per Hostname, die IP-Adressen wechseln (Cloudflare). Ist der Zugriff gesperrt, hat ClamAV keine Signaturdatenbank und alle E-Mails über das Gateway werden zurückgestellt (`451 4.3.5`). |
| Ihr eigener Loki-Endpunkt (z. B. `loki.example.com`) | `443` | TCP | Optional. Nur erforderlich, wenn Sie eine eigene Loki-Instanz bereitstellen, an die der Stack Logs senden soll (Alloy → Loki) |
| Update-Server von Alpine, AlmaLinux usw. | `80, 443` | TCP | Verschiedene Update-Server - https://hub.docker.com/ |
| Ziel-Mailserver | `25` | TCP | Zustellung ausgehender E-Mails via MX-Lookup oder Zustellung an den nächsten MTA, der als Outbound-Server konfiguriert ist. |
| DNS-Server | `53` | UDP+TCP | Ausgehend an öffentliche DNS-Server |
| `ntp.metas.ch` (Standard-NTP-Server) | `123` | UDP | NTP synchronisiert die Uhren von Computern, Servern, Netzwerkgeräten und virtuellen Maschinen mit präzisen Zeitquellen |
| WireGuard-Peers (HIN-Netzwerk) | `19818` | UDP+TCP | WireGuard – Verschlüsselter Tunnel für die Agent-zu-Agent-Kommunikation <br> <details class="note"><summary>HIN Gateway Central Server</p></summary><p>Aktuell verwendet HIN Gateway Central die folgende IPv4-Adresse: `185.98.123.16`. Unter unwahrscheinlichen Umständen könnte auch eine beliebige andere IP-Adresse aus der [Cloudscale-ASN-Liste](https://www.ip2location.com/as59414) verwendet werden.</p></details> |
| `witness-{1,2,3}.verify-mail.hin-infra.ch` | `443` | TCP | HIN KERI-Witness-Pool - erforderlich für die Verifizierung von Agent-Identitäten (idagent / watcher) |
| `app.hin.ch` | `443` | TCP | HIN Mitglieder- / Maildomain-Liste (mxengine) |
| `apisix.verify-mail.hin-infra.ch` | `443` | TCP | Registrierung des HIN Gateways beim Onboarding (Dashboard) |

!!! note "Eigenen NTP-Server verwenden"

    Die Appliance ist standardmässig auf `ntp.metas.ch` (Eidgenössisches Institut für Metrologie)
    eingestellt. Wenn Ihr Netzwerk ausgehendes NTP nicht zulässt, konfigurieren Sie einen eigenen
    Zeitserver, anstatt Port `123` ins Internet zu öffnen - ein interner Server wird vollständig
    unterstützt.

    Erstellen Sie dazu auf der Appliance die folgende Datei und laden Sie die Konfiguration
    neu. Sie können beliebig viele Server angeben, einen pro Zeile:

    ```bash
    sudo tee /var/data/vereign/chrony/ntp.sources <<'EOF'
    pool ntp1.example.local iburst
    pool ntp2.example.local iburst
    EOF
    sudo chronyc reload sources
    chronyc sources -v
    ```

    Die Datei muss genau `ntp.sources` heissen. Unter diesem Namen ersetzt Ihre Liste die
    Standardeinstellung; unter jedem anderen Namen wird sie stattdessen zur Standardeinstellung
    hinzugefügt. Löschen Sie die Datei und laden Sie neu, um zu `ntp.metas.ch` zurückzukehren.

    Eine korrekte Uhrzeit ist nicht optional. Weicht die Uhr ab, schlagen Zertifikatsprüfung,
    Nachrichtensignierung und Anmeldesitzungen auf schwer diagnostizierbare Weise fehl.

!!! note "Wichtiger Hinweis zum Betrieb auf Microsoft Azure"
    **Betrieb auf Microsoft Azure**
    Für die SMTP-Relay-Anbindung des HIN Gateways an Exchange Online muss ausgehender Datenverkehr über TCP-Port 25 möglich sein.

    Microsoft Azure blockiert ausgehende Verbindungen über Port 25 bei den meisten Subscription-Modellen. HIN kann die Verfügbarkeit oder Freischaltung dieses Ports durch Microsoft nicht beeinflussen. Der Betrieb des HIN Gateways auf Azure ist deshalb **kein standardmässig unterstütztes Deployment-Szenario**. Ausnahmen bestehen insbesondere für [bestimmte Enterprise-Subscriptions von Microsoft](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-network/troubleshoot-outbound-smtp-connectivity). Prüfen Sie deshalb vor einer Installation auf Azure, ob Ihre Subscription ausgehenden SMTP-Verkehr über TCP-Port 25 erlaubt.
    
    Bei Fragen zur geeigneten Betriebsvariante wenden Sie sich bitte frühzeitig an Ihre HIN Ansprechperson.

??? tip "Firewall-Hinweis"

    Abhängig von Ihrer Firewall- oder NAT-Konfiguration müssen Sie den Datenverkehr für die erforderlichen Ports möglicherweise explizit zulassen. Weitere Informationen finden Sie in der Dokumentation Ihrer Firewall bzw. NAT-Konfiguration.

    Die VM muss **eingehende** Verbindungen auf den erforderlichen Dienstports **akzeptieren** und **Antworten zurück** an den Anfragenden senden können. Bei einer zustandsbehafteten Firewall (z. B. `iptables` mit `conntrack`) wird der Rückverkehr durch die `ESTABLISHED,RELATED`-Regeln automatisch zugelassen.

    Beispiel für eine `iptables`-Konfiguration:

    ```bash
    # Rückverkehr für bestehende Verbindungen zulassen
    iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

    # Eingehende TCP-Verbindungen zu den offenen Ports zulassen
    iptables -A INPUT -p tcp -m multiport --dports 25,19818 -j ACCEPT

    # Ausgehende TCP-Verbindungen zu den offenen Ports zulassen
    iptables -A OUTPUT -p tcp -m multiport --dports 25,19818 -j ACCEPT

    # Eingehenden UDP-Port 19818 für WireGuard zulassen
    iptables -A INPUT -p udp --dport 19818 -j ACCEPT

    # Ausgehenden UDP-Port 19818 für WireGuard zulassen
    iptables -A OUTPUT -p udp --dport 19818 -j ACCEPT

    # Zusätzliche Dienste, die von der VM erreichbar sein müssen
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

!!! tip "Kunden mit 3 oder weniger Domains"
    - HIN empfiehlt, alle Domains auf einmal zu migrieren.
    - HIN unterstützt den Kunden bei der erfolgreichen Migration der ersten Domain.
    - Sobald die erste Domain erfolgreich migriert wurde, kann der Kunde die übrigen Domains eigenständig migrieren.
    - Dieser Ansatz hält die Migration einfach und vermeidet die Notwendigkeit einer parallelen Umgebung.

!!! note "Kunden mit mehr als 3 Domains"
    - HIN empfiehlt, eine parallele Umgebung neben dem bestehenden MGW einzurichten.
    - Die Domains können anschliessend schrittweise in die neue Umgebung migriert werden.
    - HIN unterstützt den Kunden bei der erfolgreichen Migration der ersten Domain.
    - Nach der ersten erfolgreichen Migration kann der Kunde entscheiden, wie und wann die übrigen Domains in die neue Umgebung verschoben werden.

## Kontaktieren Sie uns

!!! tip "Support"

    Bei Fragen oder Problemen im Zusammenhang mit der Bereitstellung und dem Betrieb der HIN Mail (Stargate)-Appliance wenden Sie sich bitte an den HIN-Support.

    Bitte fügen Sie relevante Informationen wie den Kundennamen, die Appliance-Version und Screenshots/[Logs](./Docker-advanced.md#logs-an-den-support-senden) hinzu, um die Bearbeitung Ihres Anliegens zu beschleunigen.

---

[![documentation](https://img.shields.io/github/check-runs/Health-Info-Net-AG/Stargate-deployment/main?nameFilter=Build%20documentation&style=for-the-badge&label=Documentation%20Build)](https://github.com/Health-Info-Net-AG/Stargate-deployment/actions/workflows/documentation.yml)
[![commit](https://img.shields.io/endpoint?style=for-the-badge&url=https://health-info-net-ag.github.io/Stargate-deployment/badges/build.json)](https://github.com/Health-Info-Net-AG/Stargate-deployment)
