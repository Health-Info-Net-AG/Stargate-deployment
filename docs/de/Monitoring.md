# Überwachung und Logs

Stargate enthält integrierte Überwachungs- und Log-Sammeldienste, die neben den Anwendungscontainern laufen.

## Komponenten

| Dienst | Port | Zweck |
|---------|------|---------|
| node-exporter | `9100` | Host-Metriken (CPU, Speicher, Festplatte, Netzwerk) für Prometheus |
| version-collector | - | Sammelt App-Versionen von `/liveness`-Endpunkten |
| Alloy | `12345` | Docker-Log-Sammler – sendet Container-Logs an Loki |
| Loki | `3100` (intern) | Lokales Log-Aggregations-Backend |
| Dozzle | `8190` | Webbasierter Container-Log-Viewer (HTTPS, Keycloak-SSO; optional) |
| oauth2-proxy | `8190` | OIDC-Relying-Party, die den Dozzle-Zugriff authentifiziert (mit Dozzle) |
| snmpd | `161/udp` | SNMP v2c, nur lesend: System, CPU, Arbeitsspeicher und Festplatten (nur HIN Gateway VM; optional) |

---

## Dozzle – Lokaler Log-Viewer

Dozzle bietet eine webbasierte Benutzeroberfläche zum Anzeigen von Echtzeit-Logs aller Stargate-Container. Es ist optional und wird durch Setzen von `DOZZLE_ENABLED="true"` in `customer-config.sh` aktiviert.

Der Zugriff wird durch **Keycloak** geschützt: Ein `oauth2-proxy` sitzt vor Dozzle und erfordert dieselbe Anmeldung wie das Dashboard (die `stargate`-Realm). Dozzle selbst wird nicht direkt exponiert.

**Zugriff:** Öffnen Sie `https://<SERVER_IP>:8190` in einem Browser und melden Sie sich mit Ihren HIN-Gateway (Keycloak)-Anmeldeinformationen an.

!!! note
    Port `8190` (HTTPS) muss von Ihrem Netzwerk aus erreichbar sein. Wenn Sie den Zugriff nach IP oder Firewall einschränken, erlauben Sie `8190/tcp` wie für das Dashboard und Keycloak.

Logs sind nach Dienst organisiert. Durch Auswahl eines bestimmten Dienstes können Sie die entsprechenden Logeinträge und Details anzeigen.

![Dozzle-Übersicht](./assets/dozzle-overview.png)

---

## Grafana Alloy – Log-Weiterleitung

Grafana Alloy sammelt Logs von allen Stargate-Anwendungscontainern und schreibt sie in die lokale Loki-Instanz. Optional können Logs auch an einen entfernten Loki-kompatiblen Endpunkt für die zentralisierte Überwachung weitergeleitet werden.

### Wie es funktioniert

1. Alloy entdeckt Stargate-Container über den Docker-Socket
2. Logs werden immer in die **lokale Loki**-Instanz geschrieben (vom Dashboard für den Log-Export verwendet)
3. Wenn eine entfernte Loki-URL konfiguriert ist, werden Logs **zusätzlich** an diesen Endpunkt weitergeleitet

### Konfiguration der entfernten Log-Weiterleitung

Navigieren Sie im HIN-Gateway-Dashboard zur Seite **Einstellungen**. Geben Sie im Abschnitt **Grafana Alloy** die Loki-Push-URL Ihres entfernten Log-Sammlerservers ein:

![Alloy-Einstellungen](./assets/alloy-settings.png)

Die URL sollte dem Standard-Loki-Push-API-Format folgen:

```plain
https://logs.example.com/loki/api/v1/push
```

Lassen Sie das Feld leer, um die entfernte Log-Weiterleitung zu deaktivieren.

!!! note
    Änderungen werden innerhalb von 1 Minute wirksam (Alloy fragt die Dashboard-Konfiguration in diesem Intervall ab). Kein Container-Neustart ist erforderlich.

### Anforderungen auf der entfernten Seite

Ihr entfernter Loki-Endpunkt muss vom Stargate-Server über HTTPS (Port 443) erreichbar sein. Wenn Sie IP-basierte Allowlists auf Ihrem Ingress verwenden, fügen Sie die öffentliche IP des Stargate-Servers hinzu.

---

## Prometheus-Metriken

Stargate stellt Prometheus-kompatible Metrik-Endpunkte von seinen Anwendungscontainern bereit. Diese können von jedem Prometheus-kompatiblen Server für die zentralisierte Metrik-Sammlung abgerufen werden.

### Verfügbare Endpunkte

| Dienst | Port | Pfad |
|---------|------|------|
| smimekeys-client | `2113` | `/metrics` |
| irisagent | `2114` | `/metrics` |
| policy | `2115` | `/metrics` |
| mxengine | `2116` | `/metrics` |
| node-exporter | `9100` | `/metrics` |
| APISIX | `9091` | `/apisix/prometheus/metrics` |

### Scrape-Konfiguration

Fügen Sie den Stargate-Server als Ziel in Ihrer Prometheus-Konfiguration hinzu. Beispiel für eine einzelne Instanz:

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

Ersetzen Sie `<STARGATE_IP>` durch die öffentliche oder private IP des Servers und `<name>` durch einen Bereitstellungsbezeichner (z.B. `prod`, `customer-name`).

!!! tip
    Die Labels `environment` und `service` ermöglichen das Filtern in Grafana-Dashboards über mehrere Stargate-Instanzen hinweg.

### Firewall-Anforderungen

Die Metrik-Ports (`2113`-`2116`, `9091`, `9100`) verfügen über keine Authentifizierung. Beschränken Sie sie so, dass sie **nur** von Ihrem Prometheus-Server aus erreichbar sind und niemals aus dem Internet.

Wenn Sie den Zugriff nach IP freigeben, fügen Sie nur die IP Ihres Überwachungsservers hinzu.

---

## Node Exporter

Der node-exporter-Dienst stellt standardmäßige Host-Metriken (CPU, Speicher, Festplatten-I/O, Netzwerk) auf Port **9100** bereit. Er enthält auch einen Textfile-Collector, der benutzerdefinierte Metriken vom version-collector-Sidecar (Anwendungsversionsinformationen) bereitstellt.

---

## SNMP

Die HIN Gateway VM kann SNMP-Abfragen Ihres Überwachungssystems beantworten (zum Beispiel PRTG, Zabbix, Checkmk oder LibreNMS). SNMP ist standardmäßig ausgeschaltet.

- SNMP v2c, nur lesend, auf UDP-Port `161` (nur IPv4)
- Abfragen sind nur von den Überwachungsservern möglich, die Sie angeben, und nur mit Ihrem Community-String
- Geliefert werden Systeminformationen, CPU, Arbeitsspeicher und die Belegung beider Festplatten. Netzwerkschnittstellen sind nicht enthalten

!!! note
    Diese Einstellungen funktionieren nur mit dem VM-Image des HIN Gateway. Auf einem Server, auf dem Sie das HIN Gateway selbst mit Docker installiert haben, haben sie keine Wirkung: Installieren und konfigurieren Sie dort `net-snmp` direkt auf dem Host.

### Einstellungen

Die SNMP-Einstellungen stehen in `/var/data/vereign/customer-config.sh`:

| Einstellung | Beschreibung |
|---------|-------------|
| `SNMP_ENABLED` | `"true"` schaltet SNMP ein, `"false"` (Standard) schaltet es aus |
| `SNMP_COMMUNITY` | Erforderlich. 8 bis 64 Zeichen aus `A-Z`, `a-z`, `0-9` und `. _ ~ -`. Behandeln Sie den Community-String wie ein Passwort: SNMP v2c überträgt ihn unverschlüsselt |
| `SNMP_ALLOWED_SOURCES` | Erforderlich. IPv4-Adressen oder -Netze Ihrer Überwachungsserver, durch Leerzeichen getrennt. Geben Sie ein Netz mit seiner Netzadresse an (`10.0.1.0/24`, nicht `10.0.1.5/24`). `0.0.0.0` und `/0` werden nicht akzeptiert |
| `SNMP_LOCATION` | Optional. Wird als `sysLocation` gemeldet |
| `SNMP_CONTACT` | Optional. Wird als `sysContact` gemeldet |

`SNMP_LOCATION` und `SNMP_CONTACT` dürfen bis zu 255 Zeichen lang sein, aber kein `"`, `` ` ``, `$` oder `\` enthalten.

### SNMP einschalten

1. Verbinden Sie sich per SSH mit der HIN Gateway VM.
2. Öffnen Sie `/var/data/vereign/customer-config.sh` und setzen Sie die SNMP-Einstellungen, zum Beispiel:

    ```bash
    SNMP_ENABLED="true"
    SNMP_COMMUNITY="Mon1tor-Example-2026"
    SNMP_ALLOWED_SOURCES="10.0.0.5 10.0.1.0/24"
    SNMP_LOCATION="Serverraum, Bern"
    SNMP_CONTACT="it@example.com"
    ```

3. Übernehmen Sie die Einstellungen:

    ```bash
    sudo systemctl restart stargate
    ```

    Dabei werden alle Dienste des HIN Gateway neu gestartet; das dauert einige Minuten. Sendende Mailserver versuchen es erneut, es gehen also keine E-Mails verloren.

4. Erlauben Sie in Ihrer Netzwerk-Firewall UDP-Port `161` zur HIN Gateway VM nur von Ihren Überwachungsservern.

Ist eine Einstellung ungültig, bleibt SNMP ausgeschaltet und das HIN Gateway startet ansonsten normal. Den Grund zeigt dieser Befehl:

```bash
sudo journalctl -u stargate -b | grep -i snmp
```

### Funktion prüfen

Führen Sie diese Befehle auf Ihrem Überwachungsserver aus (sie benötigen die `net-snmp`-Werkzeuge). Ersetzen Sie `<community>` durch Ihren Community-String und `<GATEWAY_IP>` durch die Adresse der HIN Gateway VM:

```bash
snmpget -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.2.1.1.5.0 1.3.6.1.2.1.1.3.0
snmpwalk -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.4.1.2021.9.1.2
```

Der erste Befehl liefert den Hostnamen und die Laufzeit. Der zweite listet die beiden überwachten Festplatten, `/var` und `/var/data`.

Wenn keine Antwort kommt (Timeout):

- Das HIN Gateway antwortet nicht auf einen falschen Community-String oder eine Adresse, die nicht in `SNMP_ALLOWED_SOURCES` steht. Liegt NAT zwischen Überwachungsserver und HIN Gateway, tragen Sie die Adresse nach dem NAT ein.
- Prüfen Sie, ob Ihre Firewall UDP-Port `161` erlaubt.
- Prüfen Sie auf der HIN Gateway VM, ob `systemctl is-active snmpd` den Wert `active` zeigt, und suchen Sie mit dem `journalctl`-Befehl oben nach SNMP-Meldungen. Fehler des SNMP-Dienstes selbst zeigt `sudo journalctl -u snmpd`.

### SNMP ausschalten

Setzen Sie `SNMP_ENABLED="false"` in `/var/data/vereign/customer-config.sh` und führen Sie `sudo systemctl restart stargate` aus.

### Werte für Ihr Überwachungssystem

| Was | Objekt | OID | Hinweise |
|------|--------|-----|-------|
| Hostname | `sysName.0` | `.1.3.6.1.2.1.1.5.0` |  |
| Laufzeit | `sysUpTime.0` | `.1.3.6.1.2.1.1.3.0` | Zeit seit dem Start des SNMP-Dienstes, in Hundertstelsekunden |
| Standort | `sysLocation.0` | `.1.3.6.1.2.1.1.6.0` | Aus `SNMP_LOCATION` |
| Kontakt | `sysContact.0` | `.1.3.6.1.2.1.1.4.0` | Aus `SNMP_CONTACT` |
| CPU-Last pro Kern | `hrProcessorLoad` | `.1.3.6.1.2.1.25.3.3.1.2` | Prozent, Mittelwert der letzten Minute, eine Zeile pro Kern |
| Load Average | `laLoad` | `.1.3.6.1.4.1.2021.10.1.3` | Zeilen `.1`, `.2` und `.3`: 1, 5 und 15 Minuten |
| Arbeitsspeicher gesamt | `memTotalReal.0` | `.1.3.6.1.4.1.2021.4.5.0` | kB |
| Verfügbarer Arbeitsspeicher | `memAvailReal.0` | `.1.3.6.1.4.1.2021.4.6.0` | kB. Verwenden Sie diesen Wert für Speicher-Alarme |
| Festplatte | `dskPath` | `.1.3.6.1.4.1.2021.9.1.2` | `/var` (OS-Festplatte) und `/var/data` (Datenfestplatte) |
| Festplattenbelegung | `dskPercent` | `.1.3.6.1.4.1.2021.9.1.9` | Prozent. Verwenden Sie diesen Wert für Festplatten-Alarme |
| Festplattengröße | `dskTotal` | `.1.3.6.1.4.1.2021.9.1.6` | kB. Für Festplatten über 2 TB `dskTotalHigh` und `dskTotalLow` (`.9.1.12` und `.9.1.11`) verwenden |
| Freier Speicherplatz | `dskAvail` | `.1.3.6.1.4.1.2021.9.1.7` | kB. Für Festplatten über 2 TB `dskAvailHigh` und `dskAvailLow` (`.9.1.14` und `.9.1.13`) verwenden |

!!! note "Festplatten und Arbeitsspeicher in automatisch erkannten Sensoren"
    Viele Überwachungssysteme lesen von sich aus auch die HOST-RESOURCES-Speichertabelle (`hrStorageTable`, `.1.3.6.1.2.1.25.2.3`). Auf der HIN Gateway VM listet diese Tabelle die OS-Festplatte mehrfach (`/var`, `/etc`, `/sysroot`, `/boot` und weitere sind Ansichten derselben Festplatte) sowie einige kleine Dateisysteme im Arbeitsspeicher (`/run`, `/tmp`, `/dev/shm`). `/run/user/...` erscheint nur, solange jemand angemeldet ist. In derselben Tabelle zählt "Physical memory" den Dateicache als belegt und liegt daher meist nahe 100 %. Verwenden Sie für Alarme `dskPercent` und `memAvailReal` aus der Tabelle oben.

!!! tip
    Eine Änderung der SNMP-Einstellungen startet den SNMP-Dienst neu und setzt `sysUpTime` zurück. Manche Überwachungssysteme melden das als Neustart. Ein Neustart des HIN Gateway ohne SNMP-Änderungen startet den SNMP-Dienst nicht neu.

---

## Zusammenfassung der exponierten Ports

| Port | Dienst | Protokoll | Zweck |
|------|---------|----------|---------|
| `8190` | Dozzle (via oauth2-proxy) | HTTPS | Authentifizierter Log-Viewer-UI (Keycloak-SSO) |
| `9100` | node-exporter | HTTP | Host-Metriken (Prometheus) |
| `2113` | smimekeys-client | HTTP | App-Metriken (Prometheus) |
| `2114` | irisagent | HTTP | App-Metriken (Prometheus) |
| `2115` | policy | HTTP | App-Metriken (Prometheus) |
| `2116` | mxengine | HTTP | App-Metriken (Prometheus) |
| `9091` | APISIX | HTTP | Gateway-Metriken (Prometheus) |
| `161` | snmpd | UDP (SNMP v2c) | Host-Metriken (SNMP, nur HIN Gateway VM; optional) |