# Third-Party Licenses

This document lists the licenses of third-party software components used in the Stargate (HIN MGW) deployment.

---

## Dozzle

- **Component:** Dozzle - Real-time Docker log viewer
- **Image:** `amir20/dozzle:v10.5.0`
- **License:** MIT License
- **Copyright:** Copyright (c) 2025 Amir Raminfar
- **Source:** https://github.com/amir20/dozzle
- **License Text:** https://github.com/amir20/dozzle/blob/master/LICENSE

---

## PostgreSQL

- **Component:** PostgreSQL Database Server
- **Image:** `postgres:18-alpine`
- **License:** PostgreSQL License (BSD-like)
- **Copyright:** Copyright (c) 1996-2024, The PostgreSQL Global Development Group
- **Source:** https://www.postgresql.org/about/licence/
- **License Text:** https://www.postgresql.org/about/licence/

---

## Prometheus Node Exporter

- **Component:** Prometheus Node Exporter - System metrics collector
- **Image:** `prom/node-exporter:latest`
- **License:** Apache License 2.0
- **Copyright:** Copyright The Prometheus Authors
- **Source:** https://github.com/prometheus/node_exporter
- **License Text:** https://github.com/prometheus/node_exporter/blob/main/LICENSE

---

## Grafana Alloy

- **Component:** Alloy - Open-source OpenTelemetry Collector distribution
- **Image:** `grafana/alloy:v1.16.1`
- **License:** Apache License 2.0
- **Copyright:** Copyright Grafana Labs
- **Source:** https://github.com/grafana/alloy
- **License Text:** https://github.com/grafana/alloy/blob/main/LICENSE

---

## SeaweedFS

- **Component:** SeaweedFS - S3-compatible distributed object storage
- **Image:** `chrislusf/seaweedfs:4.32`
- **License:** Apache License 2.0
- **Copyright:** Copyright (c) 2019 Chris Lu
- **Source:** https://github.com/seaweedfs/seaweedfs
- **License Text:** https://github.com/seaweedfs/seaweedfs/blob/master/LICENSE

---

## HashiCorp Vault

- **Component:** HashiCorp Vault - Secrets management
- **Image:** `hashicorp/vault:1.19.0`
- **License:** Business Source License 1.1 (BUSL 1.1)
- **Copyright:** Copyright (c) 2024 IBM Corp.
- **Source:** https://github.com/hashicorp/vault
- **License Text:** https://github.com/hashicorp/vault/blob/main/LICENSE

---

## Stalwart Mail Server

- **Component:** Stalwart Mail Server (MTA)
- **Image:** `stalwartlabs/stalwart:v1.2.2`
- **License:** dual-licensed: GNU Affero General Public License v3.0 (AGPL-3.0-only) and the Stalwart Enterprise License v2 (SELv2)
- **Copyright:** Copyright (c) 2020-2026 Stalwart Labs Ltd.
- **Source:** https://github.com/stalwartlabs/stalwart
- **License Text:** https://github.com/stalwartlabs/stalwart/tree/main/LICENSES

---

## Stalwart Migrate

- **Component:** Stalwart Migrate - one-time 0.16 to 1.x store migration tool (run by the appliance at the Stalwart 1.x cutover)
- **Image:** `stalwartlabs/stalwart-migrate:1.0.9`
- **License:** dual-licensed: GNU Affero General Public License v3.0 (AGPL-3.0-only) and the Stalwart Enterprise License v2 (SELv2)
- **Copyright:** Copyright (c) Stalwart Labs Ltd.
- **Source:** https://github.com/stalwartlabs/stalwart-migrate
- **License Text:** https://github.com/stalwartlabs/stalwart-migrate/tree/main/LICENSES

---

## Alpine Linux

- **Component:** Alpine Linux - Minimal Linux distribution (used as base for version-collector)
- **Image:** `alpine:latest`
- **License:** GPL v2+ (system components); individual packages have their own licenses
- **Copyright:** Copyright (c) 2012-2024 Alpine Linux Project
- **Source:** https://alpinelinux.org/
- **License Text:** https://gitlab.alpinelinux.org/alpine/aports/-/blob/master/main/alpine-baselayout/LICENSE

---

## Docker

- **Component:** Docker Engine & Docker Compose (runtime)
- **License:** Apache License 2.0 (Moby project); Docker Engine uses various licenses
- **Source:** https://www.docker.com/
- **Note:** Docker is a runtime dependency, not distributed with this project.

---

## Summary

| Component | License | Type |
|---|---|---|
| Dozzle | MIT | Permissive |
| PostgreSQL | PostgreSQL License | Permissive |
| Node Exporter | Apache 2.0 | Permissive |
| Alloy | Apache 2.0 | Permissive |
| MinIO | AGPL v3 | Copyleft |
| HashiCorp Vault | BUSL 1.1 | Source-available |
| Stalwart | AGPL v3 / SELv2 (dual) | Copyleft |
| Alpine Linux | GPL v2+ | Copyleft (base OS) |

All components are used as unmodified Docker containers. No source code from these projects has been modified or incorporated into this repository.
