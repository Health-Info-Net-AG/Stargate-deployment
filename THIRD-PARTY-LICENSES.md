# Third-Party Licenses

This document lists the licenses of third-party software components used in the Verimesh Mail Gateway (formerly Stargate) deployment. Image versions are the ones pinned in `docker-compose/docker-compose.yml`.

---

## Apache APISIX

- **Component:** Apache APISIX - API gateway in front of the internal service endpoints
- **Image:** `apache/apisix:3.21.0-redhat`
- **License:** Apache License 2.0
- **Copyright:** Copyright The Apache Software Foundation
- **Source:** https://github.com/apache/apisix
- **License Text:** https://github.com/apache/apisix/blob/master/LICENSE

---

## AWS CLI

- **Component:** AWS Command Line Interface - S3 client for the SeaweedFS bucket initialization
- **Image:** `amazon/aws-cli:2.43.7`
- **License:** Apache License 2.0
- **Copyright:** Copyright Amazon.com, Inc. or its affiliates
- **Source:** https://github.com/aws/aws-cli
- **License Text:** https://github.com/aws/aws-cli/blob/v2/LICENSE.txt

---

## Caddy

- **Component:** Caddy - TLS reverse proxy for the dashboard, Keycloak and Dozzle
- **Image:** `caddy:2.11.9-alpine`
- **License:** Apache License 2.0
- **Copyright:** Copyright Matthew Holt and The Caddy Authors
- **Source:** https://github.com/caddyserver/caddy
- **License Text:** https://github.com/caddyserver/caddy/blob/master/LICENSE

---

## ClamAV

- **Component:** ClamAV - Anti-virus scanner, used as a milter by Stalwart
- **Image:** `clamav/clamav:1.5.5`
- **License:** GNU General Public License v2.0 (GPL-2.0)
- **Copyright:** Copyright (C) Cisco Systems, Inc. and/or its affiliates
- **Source:** https://github.com/Cisco-Talos/clamav
- **License Text:** https://github.com/Cisco-Talos/clamav/blob/main/COPYING.txt

---

## Docker Autoheal

- **Component:** Autoheal - Restarts containers that report unhealthy
- **Image:** `willfarrell/autoheal:latest` (pinned by digest in `docker-compose.yml`)
- **License:** MIT License
- **Copyright:** Copyright (c) 2018 Will Farrell
- **Source:** https://github.com/willfarrell/docker-autoheal
- **License Text:** https://github.com/willfarrell/docker-autoheal/blob/main/LICENSE

---

## Dozzle

- **Component:** Dozzle - Real-time Docker log viewer
- **Image:** `amir20/dozzle:v11.5.0`
- **License:** MIT License
- **Copyright:** Copyright (c) 2025 Amir Raminfar
- **Source:** https://github.com/amir20/dozzle
- **License Text:** https://github.com/amir20/dozzle/blob/master/LICENSE

---

## Grafana Alloy

- **Component:** Alloy - Open-source OpenTelemetry Collector distribution, collects the container logs
- **Image:** `grafana/alloy:v1.23.0`
- **License:** Apache License 2.0
- **Copyright:** Copyright Grafana Labs
- **Source:** https://github.com/grafana/alloy
- **License Text:** https://github.com/grafana/alloy/blob/main/LICENSE

---

## Grafana Loki

- **Component:** Loki - Local log storage
- **Image:** `grafana/loki:3.7.11`
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **Copyright:** Copyright Grafana Labs
- **Source:** https://github.com/grafana/loki
- **License Text:** https://github.com/grafana/loki/blob/main/LICENSE

---

## HashiCorp Vault

- **Component:** HashiCorp Vault - Secrets management
- **Image:** `hashicorp/vault:1.21.4`
- **License:** Business Source License 1.1 (BUSL 1.1)
- **Copyright:** Copyright (c) 2024 IBM Corp.
- **Source:** https://github.com/hashicorp/vault
- **License Text:** https://github.com/hashicorp/vault/blob/main/LICENSE
- **Note:** The same Vault release is also the base image of `healthinfonetag/gateway-init`, which ships the Vault CLI.

---

## Keycloak

- **Component:** Keycloak - OpenID Connect identity provider for the dashboard and Dozzle
- **Image:** `quay.io/keycloak/keycloak:26.8.2`
- **License:** Apache License 2.0
- **Copyright:** Copyright Red Hat, Inc. and other contributors
- **Source:** https://github.com/keycloak/keycloak
- **License Text:** https://github.com/keycloak/keycloak/blob/main/LICENSE.txt

---

## NATS

- **Component:** NATS Server - Messaging between the dashboard and the services
- **Image:** `nats:2.15.3-alpine`
- **License:** Apache License 2.0
- **Copyright:** Copyright The NATS Authors
- **Source:** https://github.com/nats-io/nats-server
- **License Text:** https://github.com/nats-io/nats-server/blob/main/LICENSE

---

## OAuth2 Proxy

- **Component:** OAuth2 Proxy - Keycloak single sign-on in front of Dozzle
- **Image:** `quay.io/oauth2-proxy/oauth2-proxy:v7.15.6`
- **License:** MIT License
- **Copyright:** Copyright The OAuth2 Proxy authors
- **Source:** https://github.com/oauth2-proxy/oauth2-proxy
- **License Text:** https://github.com/oauth2-proxy/oauth2-proxy/blob/master/LICENSE

---

## PostgreSQL

- **Component:** PostgreSQL Database Server
- **Image:** `postgres:18.7-alpine`
- **License:** PostgreSQL License (BSD-like)
- **Copyright:** Copyright (c) 1996-2024, The PostgreSQL Global Development Group
- **Source:** https://www.postgresql.org/about/licence/
- **License Text:** https://www.postgresql.org/about/licence/

---

## Prometheus Node Exporter

- **Component:** Prometheus Node Exporter - System metrics collector
- **Image:** `prom/node-exporter:v1.13.1`
- **License:** Apache License 2.0
- **Copyright:** Copyright The Prometheus Authors
- **Source:** https://github.com/prometheus/node_exporter
- **License Text:** https://github.com/prometheus/node_exporter/blob/main/LICENSE

---

## SeaweedFS

- **Component:** SeaweedFS - S3-compatible distributed object storage
- **Image:** `chrislusf/seaweedfs:4.57`
- **License:** Apache License 2.0
- **Copyright:** Copyright (c) 2019 Chris Lu
- **Source:** https://github.com/seaweedfs/seaweedfs
- **License Text:** https://github.com/seaweedfs/seaweedfs/blob/master/LICENSE

---

## Stalwart Mail Server

- **Component:** Stalwart Mail Server (MTA)
- **Image:** `stalwartlabs/stalwart:v0.16.27`
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **Copyright:** Copyright (c) 2020-2026 Stalwart Labs Ltd.
- **Source:** https://github.com/stalwartlabs/stalwart
- **License Text:** https://github.com/stalwartlabs/stalwart/blob/main/LICENSE

---

## Alpine Linux

- **Component:** Alpine Linux - Minimal Linux distribution (used as base for version-collector)
- **Image:** `alpine:3.25.0`
- **License:** GPL v2+ (system components); individual packages have their own licenses
- **Copyright:** Copyright (c) 2012-2024 Alpine Linux Project
- **Source:** https://alpinelinux.org/
- **License Text:** https://gitlab.alpinelinux.org/alpine/aports/-/blob/master/main/alpine-baselayout/LICENSE

---

## Docker

- **Component:** Docker Engine & Docker Compose (runtime)
- **License:** Apache License 2.0 (Moby project); Docker Engine uses various licenses
- **Source:** https://www.docker.com/
- **Note:** Docker is a runtime dependency, not distributed with this project. The bootc VM image ships it and lists it in its own Third Party Notice (svdh/almalinux-bootc).

---

## Summary

| Component | License | Type |
|---|---|---|
| Apache APISIX | Apache 2.0 | Permissive |
| AWS CLI | Apache 2.0 | Permissive |
| Caddy | Apache 2.0 | Permissive |
| ClamAV | GPL v2 | Copyleft |
| Docker Autoheal | MIT | Permissive |
| Dozzle | MIT | Permissive |
| Grafana Alloy | Apache 2.0 | Permissive |
| Grafana Loki | AGPL v3 | Copyleft |
| HashiCorp Vault | BUSL 1.1 | Source-available |
| Keycloak | Apache 2.0 | Permissive |
| NATS | Apache 2.0 | Permissive |
| OAuth2 Proxy | MIT | Permissive |
| PostgreSQL | PostgreSQL License | Permissive |
| Node Exporter | Apache 2.0 | Permissive |
| SeaweedFS | Apache 2.0 | Permissive |
| Stalwart | AGPL v3 | Copyleft |
| Alpine Linux | GPL v2+ | Copyleft (base OS) |

All components are used as unmodified Docker containers. No source code from these projects has been modified or incorporated into this repository.
