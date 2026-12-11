# Monitoraggio e Log

Stargate include servizi integrati di monitoraggio e raccolta log che vengono eseguiti insieme ai container delle applicazioni.

## Componenti

| Servizio | Porta | Scopo |
|---------|------|---------|
| node-exporter | `9100` | Metriche a livello host (CPU, memoria, disco, rete) per Prometheus |
| version-collector | - | Raccoglie le versioni delle app dagli endpoint `/liveness` |
| Alloy | `12345` | Collettore di log Docker - invia i log dei container a Loki |
| Loki | `3100` (interno) | Backend locale di aggregazione log |
| Dozzle | `8190` | Visualizzatore di log dei container basato sul web (HTTPS, SSO Keycloak; opzionale) |
| oauth2-proxy | `8190` | Parte affidabile OIDC che autentica l'accesso Dozzle (con Dozzle) |
| snmpd | `161/udp` | SNMP v2c, sola lettura: sistema, CPU, memoria e dischi (solo VM HIN Gateway; opzionale) |

---

## Dozzle - Visualizzatore di log locale

Dozzle fornisce un'interfaccia web per visualizzare i log in tempo reale di tutti i container Stargate. È opzionale e abilitato impostando `DOZZLE_ENABLED="true"` in `customer-config.sh`.

L'accesso è protetto da **Keycloak**: un `oauth2-proxy` si trova davanti a Dozzle e richiede lo stesso login del dashboard (il realm `stargate`). Dozzle stesso non è esposto direttamente.

**Accesso:** aprire `https://<IP_SERVER>:8190` in un browser e accedere con le credenziali HIN Gateway (Keycloak).

!!! note
    La porta `8190` (HTTPS) deve essere raggiungibile dalla tua rete. Se limiti l'accesso per IP o firewall, consenti `8190/tcp` come fai per il dashboard e Keycloak.

I log sono organizzati per servizio. Selezionando un servizio specifico, è possibile visualizzare le relative voci di log e i dettagli.

![Panoramica Dozzle](./assets/dozzle-overview.png)

---

## Grafana Alloy - Inoltro log

Grafana Alloy raccoglie i log da tutti i container delle applicazioni Stargate e li scrive nell'istanza Loki locale. Opzionalmente, i log possono anche essere inoltrati a un endpoint remoto compatibile con Loki per il monitoraggio centralizzato.

### Come funziona

1. Alloy scopre i container Stargate tramite il socket Docker
2. I log vengono sempre scritti nell'istanza **Loki locale** (utilizzata dal dashboard per l'esportazione dei log)
3. Se un URL Loki remoto è configurato, i log vengono **inoltrati anche** a quell'endpoint

### Configurazione dell'inoltro log remoto

Dal dashboard HIN Gateway, navigare alla pagina **Impostazioni**. Nella sezione **Grafana Alloy**, inserire l'URL di push Loki del server di raccolta log remoto:

![Impostazioni Alloy](./assets/alloy-settings.png)

L'URL deve seguire il formato standard dell'API di push Loki:

```plain
https://logs.example.com/loki/api/v1/push
```

Lasciare il campo vuoto per disabilitare l'inoltro log remoto.

!!! note
    Le modifiche hanno effetto entro 1 minuto (Alloy interroga la configurazione del dashboard a quell'intervallo). Non è necessario riavviare il container.

### Requisiti lato remoto

Il tuo endpoint Loki remoto deve essere raggiungibile dal server Stargate via HTTPS (porta 443). Se utilizzi l'inserimento in whitelist basato su IP sul tuo ingress, aggiungi l'IP pubblico del server Stargate.

---

## Metriche Prometheus

Stargate espone endpoint di metriche compatibili con Prometheus dai suoi container applicativi. Questi possono essere raccolti da qualsiasi server compatibile con Prometheus per la raccolta centralizzata delle metriche.

### Endpoint disponibili

| Servizio | Porta | Percorso |
|---------|------|------|
| smimekeys-client | `2113` | `/metrics` |
| irisagent | `2114` | `/metrics` |
| policy | `2115` | `/metrics` |
| mxengine | `2116` | `/metrics` |
| node-exporter | `9100` | `/metrics` |
| APISIX | `9091` | `/apisix/prometheus/metrics` |

### Configurazione di raccolta

Aggiungi il server Stargate come target nella configurazione di Prometheus. Esempio per una singola istanza:

```yaml
scrape_configs:
  - job_name: 'stargate-<nome>-smimekeys'
    static_configs:
      - targets: ['<IP_STARGATE>:2113']
        labels:
          environment: 'stargate-<nome>'
          service: 'smimekeys-client'
    metrics_path: /metrics

  - job_name: 'stargate-<nome>-irisagent'
    static_configs:
      - targets: ['<IP_STARGATE>:2114']
        labels:
          environment: 'stargate-<nome>'
          service: 'irisagent'
    metrics_path: /metrics

  - job_name: 'stargate-<nome>-policy'
    static_configs:
      - targets: ['<IP_STARGATE>:2115']
        labels:
          environment: 'stargate-<nome>'
          service: 'policy'
    metrics_path: /metrics

  - job_name: 'stargate-<nome>-mxengine'
    static_configs:
      - targets: ['<IP_STARGATE>:2116']
        labels:
          environment: 'stargate-<nome>'
          service: 'mxengine'
    metrics_path: /metrics

  - job_name: 'stargate-<nome>-node'
    static_configs:
      - targets: ['<IP_STARGATE>:9100']
        labels:
          environment: 'stargate-<nome>'
          service: 'node-exporter'
    metrics_path: /metrics
```

Sostituisci `<IP_STARGATE>` con l'IP pubblico o privato del server e `<nome>` con un identificatore di deployment (es., `prod`, `nome-cliente`).

!!! tip
    Le etichette `environment` e `service` consentono il filtraggio nei dashboard Grafana su più istanze Stargate.

### Requisiti firewall

Le porte delle metriche (`2113`-`2116`, `9091`, `9100`) non prevedono alcuna autenticazione. Limitarle in modo che siano raggiungibili **esclusivamente** dal server Prometheus e mai da Internet.

Se si consente l'accesso per IP, aggiungere esclusivamente l'IP del server di monitoraggio.

---

## Node Exporter

Il servizio node-exporter espone metriche standard a livello host (CPU, memoria, I/O del disco, rete) sulla porta **9100**. Include anche un raccoglitore di file di testo che espone metriche personalizzate dal sidecar version-collector (informazioni sulla versione delle applicazioni).

---

## SNMP

La VM HIN Gateway può rispondere alle richieste SNMP del sistema di monitoraggio (ad esempio PRTG, Zabbix, Checkmk o LibreNMS). SNMP è disattivato per impostazione predefinita.

- SNMP v2c, in sola lettura, sulla porta UDP `161` (solo IPv4)
- Possono interrogarlo solo i server di monitoraggio indicati, e solo con la propria community string
- Fornisce informazioni di sistema, CPU, memoria e l'occupazione di entrambi i dischi. Le interfacce di rete non sono incluse

!!! note
    Queste impostazioni funzionano solo con l'immagine VM di HIN Gateway. Su un server in cui HIN Gateway è stato installato autonomamente con Docker non hanno effetto: in quel caso installare e configurare `net-snmp` direttamente sull'host.

### Impostazioni

Le impostazioni SNMP si trovano in `/var/data/vereign/customer-config.sh`:

| Impostazione | Descrizione |
|---------|-------------|
| `SNMP_ENABLED` | `"true"` attiva SNMP, `"false"` (predefinito) lo disattiva |
| `SNMP_COMMUNITY` | Obbligatoria. Da 8 a 64 caratteri tra `A-Z`, `a-z`, `0-9` e `. _ ~ -`. Trattarla come una password: SNMP v2c la trasmette in chiaro |
| `SNMP_ALLOWED_SOURCES` | Obbligatoria. Indirizzi o reti IPv4 dei server di monitoraggio, separati da spazi. Indicare una rete con il suo indirizzo di rete (`10.0.1.0/24`, non `10.0.1.5/24`). `0.0.0.0` e `/0` non sono accettati |
| `SNMP_LOCATION` | Opzionale. Restituita come `sysLocation` |
| `SNMP_CONTACT` | Opzionale. Restituita come `sysContact` |

`SNMP_LOCATION` e `SNMP_CONTACT` possono contenere fino a 255 caratteri, ma non `"`, `` ` ``, `$` o `\`.

### Attivare SNMP

1. Connettersi alla VM HIN Gateway tramite SSH.
2. Aprire `/var/data/vereign/customer-config.sh` e impostare i parametri SNMP, ad esempio:

    ```bash
    SNMP_ENABLED="true"
    SNMP_COMMUNITY="Mon1tor-Example-2026"
    SNMP_ALLOWED_SOURCES="10.0.0.5 10.0.1.0/24"
    SNMP_LOCATION="Sala server, Berna"
    SNMP_CONTACT="it@example.com"
    ```

3. Applicare le impostazioni:

    ```bash
    sudo systemctl restart stargate
    ```

    In questo modo vengono riavviati tutti i servizi di HIN Gateway; l'operazione richiede alcuni minuti. I server di posta mittenti ritentano l'invio, quindi nessuna e-mail va persa.

4. Nel firewall di rete, consentire la porta UDP `161` verso la VM HIN Gateway solo dai server di monitoraggio.

Se un'impostazione non è valida, SNMP resta disattivato e il resto di HIN Gateway si avvia normalmente. Per vederne il motivo, eseguire:

```bash
sudo journalctl -u stargate -b | grep -i snmp
```

### Verificare il funzionamento

Eseguire questi comandi sul server di monitoraggio (richiedono gli strumenti `net-snmp`). Sostituire `<community>` con la propria community string e `<GATEWAY_IP>` con l'indirizzo della VM HIN Gateway:

```bash
snmpget -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.2.1.1.5.0 1.3.6.1.2.1.1.3.0
snmpwalk -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.4.1.2021.9.1.2
```

Il primo comando restituisce il nome host e il tempo di attività. Il secondo elenca i due dischi monitorati, `/var` e `/var/data`.

Se non arriva alcuna risposta (timeout):

- HIN Gateway non risponde a una community string errata né a un indirizzo che non è in `SNMP_ALLOWED_SOURCES`. Se tra il server di monitoraggio e HIN Gateway c'è un NAT, indicare l'indirizzo dopo il NAT.
- Verificare che il firewall consenta la porta UDP `161`.
- Sulla VM HIN Gateway, verificare che `systemctl is-active snmpd` restituisca `active` e cercare i messaggi SNMP con il comando `journalctl` indicato sopra. Gli errori del servizio SNMP stesso si vedono con `sudo journalctl -u snmpd`.

### Disattivare SNMP

Impostare `SNMP_ENABLED="false"` in `/var/data/vereign/customer-config.sh` ed eseguire `sudo systemctl restart stargate`.

### Valori per il sistema di monitoraggio

| Cosa | Oggetto | OID | Note |
|------|--------|-----|-------|
| Nome host | `sysName.0` | `.1.3.6.1.2.1.1.5.0` |  |
| Tempo di attività | `sysUpTime.0` | `.1.3.6.1.2.1.1.3.0` | Tempo trascorso dall'avvio del servizio SNMP, in centesimi di secondo |
| Posizione | `sysLocation.0` | `.1.3.6.1.2.1.1.6.0` | Da `SNMP_LOCATION` |
| Contatto | `sysContact.0` | `.1.3.6.1.2.1.1.4.0` | Da `SNMP_CONTACT` |
| Carico CPU per core | `hrProcessorLoad` | `.1.3.6.1.2.1.25.3.3.1.2` | Percentuale, media dell'ultimo minuto, una riga per core |
| Carico medio | `laLoad` | `.1.3.6.1.4.1.2021.10.1.3` | Righe `.1`, `.2` e `.3`: 1, 5 e 15 minuti |
| Memoria totale | `memTotalReal.0` | `.1.3.6.1.4.1.2021.4.5.0` | kB |
| Memoria disponibile | `memAvailReal.0` | `.1.3.6.1.4.1.2021.4.6.0` | kB. Usare questo valore per gli allarmi sulla memoria |
| Disco | `dskPath` | `.1.3.6.1.4.1.2021.9.1.2` | `/var` (disco di sistema) e `/var/data` (disco dati) |
| Occupazione del disco | `dskPercent` | `.1.3.6.1.4.1.2021.9.1.9` | Percentuale. Usare questo valore per gli allarmi sul disco |
| Dimensione del disco | `dskTotal` | `.1.3.6.1.4.1.2021.9.1.6` | kB. Per dischi oltre 2 TB usare `dskTotalHigh` e `dskTotalLow` (`.9.1.12` e `.9.1.11`) |
| Spazio libero su disco | `dskAvail` | `.1.3.6.1.4.1.2021.9.1.7` | kB. Per dischi oltre 2 TB usare `dskAvailHigh` e `dskAvailLow` (`.9.1.14` e `.9.1.13`) |

!!! note "Dischi e memoria nei sensori rilevati automaticamente"
    Molti sistemi di monitoraggio leggono automaticamente anche la tabella di archiviazione HOST-RESOURCES (`hrStorageTable`, `.1.3.6.1.2.1.25.2.3`). Sulla VM HIN Gateway questa tabella elenca più volte il disco di sistema (`/var`, `/etc`, `/sysroot`, `/boot` e altri sono viste dello stesso disco) e alcuni piccoli file system in memoria (`/run`, `/tmp`, `/dev/shm`). `/run/user/...` compare solo mentre qualcuno è connesso. Nella stessa tabella, "Physical memory" conta la cache dei file come occupata, quindi di solito è vicina al 100 %. Per gli allarmi usare `dskPercent` e `memAvailReal` della tabella sopra.

!!! tip
    Una modifica delle impostazioni SNMP riavvia il servizio SNMP e azzera `sysUpTime`. Alcuni sistemi di monitoraggio lo segnalano come un riavvio. Un riavvio di HIN Gateway senza modifiche SNMP non riavvia il servizio SNMP.

---

## Riepilogo delle porte esposte

| Porta | Servizio | Protocollo | Scopo |
|------|---------|----------|---------|
| `8190` | Dozzle (via oauth2-proxy) | HTTPS | Interfaccia di visualizzazione log autenticata (SSO Keycloak) |
| `9100` | node-exporter | HTTP | Metriche dell'host (Prometheus) |
| `2113` | smimekeys-client | HTTP | Metriche dell'app (Prometheus) |
| `2114` | irisagent | HTTP | Metriche dell'app (Prometheus) |
| `2115` | policy | HTTP | Metriche dell'app (Prometheus) |
| `2116` | mxengine | HTTP | Metriche dell'app (Prometheus) |
| `9091` | APISIX | HTTP | Metriche del gateway (Prometheus) |
| `161` | snmpd | UDP (SNMP v2c) | Metriche dell'host (SNMP, solo VM HIN Gateway; opzionale) |
