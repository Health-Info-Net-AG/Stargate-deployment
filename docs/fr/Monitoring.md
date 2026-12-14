# Surveillance et Logs

Stargate inclut des services intégrés de surveillance et de collecte de logs qui fonctionnent aux côtés des conteneurs d'application.

## Composants

| Service | Port | Objectif |
|---------|------|---------|
| node-exporter | `9100` | Métriques au niveau de l'hôte (CPU, mémoire, disque, réseau) pour Prometheus |
| version-collector | - | Collecte les versions des applications depuis les points de terminaison `/liveness` |
| Alloy | `12345` | Collecteur de logs Docker - envoie les logs des conteneurs à Loki |
| Loki | `3100` (interne) | Backend d'agrégation de logs local |
| Dozzle | `8190` | Visualisateur de logs de conteneurs basé sur le web (HTTPS, SSO Keycloak ; optionnel) |
| oauth2-proxy | `8190` | Partie fiable OIDC qui authentifie l'accès Dozzle (avec Dozzle) |
| snmpd | `161/udp` | SNMP v2c, lecture seule : système, CPU, mémoire et disques (VM HIN Gateway uniquement ; optionnel) |

---

## Dozzle - Visualisateur de logs local

Dozzle fournit une interface web pour visualiser les logs en temps réel de tous les conteneurs Stargate. Il est optionnel et activé en définissant `DOZZLE_ENABLED="true"` dans `customer-config.sh`.

L'accès est protégé par **Keycloak**: un `oauth2-proxy` se place devant Dozzle et nécessite la même connexion que le tableau de bord (le domaine `stargate`). Dozzle lui-même n'est pas exposé directement.

**Accès :** ouvrez `https://<IP_SERVEUR>:8190` dans un navigateur et connectez-vous avec vos identifiants HIN Gateway (Keycloak).

!!! note
    Le port `8190` (HTTPS) doit être accessible depuis votre réseau. Si vous restreignez l'accès par IP ou pare-feu, autorisez `8190/tcp` comme vous le faites pour le tableau de bord et Keycloak.

Les logs sont organisés par service. En sélectionnant un service spécifique, vous pouvez visualiser ses entrées de logs et détails correspondants.

![Aperçu Dozzle](./assets/dozzle-overview.png)

---

## Grafana Alloy - Transfert de logs

Grafana Alloy collecte les logs de tous les conteneurs d'application Stargate et les écrit dans l'instance Loki locale. Optionnellement, les logs peuvent également être transférés vers un point de terminaison distant compatible Loki pour une surveillance centralisée.

### Comment cela fonctionne

1. Alloy découvre les conteneurs Stargate via le socket Docker
2. Les logs sont toujours écrits dans l'instance **Loki locale** (utilisée par le tableau de bord pour l'exportation des logs)
3. Si une URL Loki distante est configurée, les logs sont **également transférés** vers ce point de terminaison

### Configurer le transfert de logs à distance

Depuis le tableau de bord HIN Gateway, accédez à la page **Paramètres**. Dans la section **Grafana Alloy**, entrez l'URL de poussée Loki de votre serveur de collecte de logs distant:

![Paramètres Alloy](./assets/alloy-settings.png)

L'URL doit suivre le format standard de l'API de poussée Loki:

```plain
https://logs.example.com/loki/api/v1/push
```

Laissez le champ vide pour désactiver le transfert de logs à distance.

!!! note
    Les modifications prennent effet dans un délai d'1 minute (Alloy interroge la configuration du tableau de bord à cet intervalle). Aucun redémarrage de conteneur n'est nécessaire.

### Exigences du côté distant

Votre point de terminaison Loki distant doit être accessible depuis le serveur Stargate via HTTPS (port 443). Si vous utilisez une liste d'autorisation basée sur IP sur votre entrée, ajoutez l'IP publique du serveur Stargate.

---

## Métriques Prometheus

Stargate expose des points de terminaison de métriques compatibles Prometheus depuis ses conteneurs d'application. Ceux-ci peuvent être récupérés par tout serveur compatible Prometheus pour une collecte centralisée des métriques.

### Points de terminaison disponibles

| Service | Port | Chemin |
|---------|------|------|
| smimekeys-client | `2113` | `/metrics` |
| irisagent | `2114` | `/metrics` |
| policy | `2115` | `/metrics` |
| mxengine | `2116` | `/metrics` |
| node-exporter | `9100` | `/metrics` |
| APISIX | `9091` | `/apisix/prometheus/metrics` |

### Configuration de récupération

Ajoutez le serveur Stargate comme cible dans votre configuration Prometheus. Exemple pour une instance unique:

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

Remplacez `<IP_STARGATE>` par l'IP publique ou privée du serveur et `<nom>` par un identifiant de déploiement (ex. `prod`, `nom-client`).

!!! tip
    Les étiquettes `environment` et `service` permettent le filtrage dans les tableaux de bord Grafana sur plusieurs instances Stargate.

### Exigences de pare-feu

Les ports de métriques (`2113`-`2116`, `9091`, `9100`) ne comportent aucune authentification. Restreignez-les afin qu'ils soient accessibles **uniquement** depuis votre serveur Prometheus, et jamais depuis Internet.

Si vous autorisez l'accès par IP, ajoutez uniquement l'IP de votre serveur de surveillance.

---

## Node Exporter

Le service node-exporter expose des métriques standard au niveau de l'hôte (CPU, mémoire, E/S disque, réseau) sur le port **9100**. Il inclut également un collecteur de fichiers texte qui expose des métriques personnalisées du sidecar version-collector (informations de version des applications).

---

## SNMP

La VM HIN Gateway peut répondre aux requêtes SNMP de votre système de surveillance (par exemple PRTG, Zabbix, Checkmk ou LibreNMS). SNMP est désactivé par défaut.

- SNMP v2c, en lecture seule, sur le port UDP `161` (IPv4 uniquement)
- Seuls les serveurs de surveillance que vous indiquez peuvent l'interroger, et uniquement avec votre chaîne de communauté
- Il fournit les informations système, le CPU, la mémoire et l'occupation des deux disques. Les interfaces réseau ne sont pas incluses

!!! note
    Ces paramètres ne fonctionnent qu'avec l'image VM de HIN Gateway. Sur un serveur où vous avez installé HIN Gateway vous-même avec Docker, ils n'ont aucun effet : installez et configurez plutôt `net-snmp` directement sur l'hôte.

### Paramètres

Les paramètres SNMP se trouvent dans `/var/data/vereign/customer-config.sh` :

| Paramètre | Description |
|---------|-------------|
| `SNMP_ENABLED` | `"true"` active SNMP, `"false"` (valeur par défaut) le désactive |
| `SNMP_COMMUNITY` | Obligatoire. 8 à 64 caractères parmi `A-Z`, `a-z`, `0-9` et `. _ ~ -`. Traitez-la comme un mot de passe : SNMP v2c la transmet en clair |
| `SNMP_ALLOWED_SOURCES` | Obligatoire. Adresses ou réseaux IPv4 de vos serveurs de surveillance, séparés par des espaces. Indiquez un réseau par son adresse réseau (`10.0.1.0/24`, et non `10.0.1.5/24`). `0.0.0.0` et `/0` ne sont pas acceptés |
| `SNMP_LOCATION` | Facultatif. Renvoyé comme `sysLocation` |
| `SNMP_CONTACT` | Facultatif. Renvoyé comme `sysContact` |

`SNMP_LOCATION` et `SNMP_CONTACT` peuvent contenir jusqu'à 255 caractères, mais pas `"`, `` ` ``, `$` ni `\`.

### Activer SNMP

1. Connectez-vous à la VM HIN Gateway en SSH.
2. Ouvrez `/var/data/vereign/customer-config.sh` et définissez les paramètres SNMP, par exemple :

    ```bash
    SNMP_ENABLED="true"
    SNMP_COMMUNITY="Mon1tor-Example-2026"
    SNMP_ALLOWED_SOURCES="10.0.0.5 10.0.1.0/24"
    SNMP_LOCATION="Salle des serveurs, Berne"
    SNMP_CONTACT="it@example.com"
    ```

3. Appliquez les paramètres :

    ```bash
    sudo systemctl restart stargate
    ```

    Cela redémarre tous les services de HIN Gateway et prend quelques minutes. Les serveurs de messagerie expéditeurs réessaient, aucun e-mail n'est donc perdu.

4. Dans votre pare-feu réseau, autorisez le port UDP `161` vers la VM HIN Gateway uniquement depuis vos serveurs de surveillance.

Si un paramètre n'est pas valide, SNMP reste désactivé et le reste de HIN Gateway démarre normalement. Pour en connaître la raison, exécutez :

```bash
sudo journalctl -u stargate -b | grep -i snmp
```

### Vérifier le fonctionnement

Exécutez ces commandes sur votre serveur de surveillance (elles nécessitent les outils `net-snmp`). Remplacez `<community>` par votre chaîne de communauté et `<GATEWAY_IP>` par l'adresse de la VM HIN Gateway :

```bash
snmpget -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.2.1.1.5.0 1.3.6.1.2.1.1.3.0
snmpwalk -v2c -c '<community>' <GATEWAY_IP> 1.3.6.1.4.1.2021.9.1.2
```

La première commande renvoie le nom d'hôte et la durée de fonctionnement. La seconde liste les deux disques surveillés, `/var` et `/var/data`.

En l'absence de réponse (délai dépassé) :

- HIN Gateway ne répond ni à une chaîne de communauté incorrecte, ni à une adresse absente de `SNMP_ALLOWED_SOURCES`. S'il y a du NAT entre le serveur de surveillance et HIN Gateway, indiquez l'adresse après le NAT.
- Vérifiez que votre pare-feu autorise le port UDP `161`.
- Sur la VM HIN Gateway, vérifiez que `systemctl is-active snmpd` affiche `active` et recherchez les messages SNMP avec la commande `journalctl` ci-dessus. Les erreurs du service SNMP lui-même s'affichent avec `sudo journalctl -u snmpd`.

### Désactiver SNMP

Définissez `SNMP_ENABLED="false"` dans `/var/data/vereign/customer-config.sh` et exécutez `sudo systemctl restart stargate`.

### Valeurs pour votre système de surveillance

| Quoi | Objet | OID | Remarques |
|------|--------|-----|-------|
| Nom d'hôte | `sysName.0` | `.1.3.6.1.2.1.1.5.0` |  |
| Durée de fonctionnement | `sysUpTime.0` | `.1.3.6.1.2.1.1.3.0` | Temps écoulé depuis le démarrage du service SNMP, en centièmes de seconde |
| Emplacement | `sysLocation.0` | `.1.3.6.1.2.1.1.6.0` | Issu de `SNMP_LOCATION` |
| Contact | `sysContact.0` | `.1.3.6.1.2.1.1.4.0` | Issu de `SNMP_CONTACT` |
| Charge CPU par cœur | `hrProcessorLoad` | `.1.3.6.1.2.1.25.3.3.1.2` | Pourcentage, moyenne sur la dernière minute, une ligne par cœur |
| Charge moyenne | `laLoad` | `.1.3.6.1.4.1.2021.10.1.3` | Lignes `.1`, `.2` et `.3` : 1, 5 et 15 minutes |
| Mémoire totale | `memTotalReal.0` | `.1.3.6.1.4.1.2021.4.5.0` | kB |
| Mémoire disponible | `memAvailReal.0` | `.1.3.6.1.4.1.2021.4.6.0` | kB. Utilisez cette valeur pour les alertes mémoire |
| Disque | `dskPath` | `.1.3.6.1.4.1.2021.9.1.2` | `/var` (disque système) et `/var/data` (disque de données) |
| Occupation du disque | `dskPercent` | `.1.3.6.1.4.1.2021.9.1.9` | Pourcentage. Utilisez cette valeur pour les alertes disque |
| Taille du disque | `dskTotal` | `.1.3.6.1.4.1.2021.9.1.6` | kB. Pour les disques de plus de 2 To, utilisez `dskTotalHigh` et `dskTotalLow` (`.9.1.12` et `.9.1.11`) |
| Espace disque libre | `dskAvail` | `.1.3.6.1.4.1.2021.9.1.7` | kB. Pour les disques de plus de 2 To, utilisez `dskAvailHigh` et `dskAvailLow` (`.9.1.14` et `.9.1.13`) |

!!! note "Disques et mémoire dans les capteurs découverts automatiquement"
    De nombreux systèmes de surveillance lisent aussi d'eux-mêmes la table de stockage HOST-RESOURCES (`hrStorageTable`, `.1.3.6.1.2.1.25.2.3`). Sur la VM HIN Gateway, cette table liste plusieurs fois le disque système (`/var`, `/etc`, `/sysroot`, `/boot` et d'autres sont des vues du même disque) ainsi que quelques petits systèmes de fichiers en mémoire (`/run`, `/tmp`, `/dev/shm`). `/run/user/...` n'apparaît que lorsqu'une personne est connectée. Dans la même table, « Physical memory » compte le cache de fichiers comme utilisé ; la valeur est donc généralement proche de 100 %. Pour les alertes, utilisez `dskPercent` et `memAvailReal` du tableau ci-dessus.

!!! tip
    Une modification des paramètres SNMP redémarre le service SNMP, ce qui remet `sysUpTime` à zéro. Certains systèmes de surveillance le signalent comme un redémarrage. Un redémarrage de HIN Gateway sans modification SNMP ne redémarre pas le service SNMP.

---

## Résumé des ports exposés

| Port | Service | Protocole | Objectif |
|------|---------|----------|---------|
| `8190` | Dozzle (via oauth2-proxy) | HTTPS | Interface de visualisation des logs authentifiée (SSO Keycloak) |
| `9100` | node-exporter | HTTP | Métriques de l'hôte (Prometheus) |
| `2113` | smimekeys-client | HTTP | Métriques de l'application (Prometheus) |
| `2114` | irisagent | HTTP | Métriques de l'application (Prometheus) |
| `2115` | policy | HTTP | Métriques de l'application (Prometheus) |
| `2116` | mxengine | HTTP | Métriques de l'application (Prometheus) |
| `9091` | APISIX | HTTP | Métriques de la passerelle (Prometheus) |
| `161` | snmpd | UDP (SNMP v2c) | Métriques de l'hôte (SNMP, VM HIN Gateway uniquement ; optionnel) |
