# Production deploy

**Approved**: 2026-12-19 - user: "Implement the plan as specified, it is attached for your reference."

## Problem

The coordinator can close a month only on a development machine. There is no production host, no durable place for Postgres or working files, no HTTPS, and no automatic publish. The operator already has an EC2 Ubuntu VM with Docker, SSH, and a Python app, and will later move the same app to a personal VPS. The public name for this app is `app.gutors.com.br`.

When this ships, a green `main` can publish `https://app.gutors.com.br` from the same Kamal config that later points at the VPS. Working files and the four production databases survive a container replace. The Python app on the VM is left running.

## Shape

This reuses the existing production `Dockerfile`, Thruster, `GET /up`, Puma `worker_timeout` 300, and Active Storage. Deploy rules that change an outcome live in config and workflow files that RSpec and file reads can reach.

1. A push to `main` -> `CI` (exists) - lint, scans, and RSpec; on success hands the commit to `Deploy` (door 4)
2. `Deploy` (door 4) - builds the image on the GitHub runner, pushes GHCR, runs `kamal deploy` over SSH to `Kamal` (door 1)
3. `Kamal` (door 1) - starts the app container from the existing `Dockerfile` (exists), talks to `Postgres accessory` (door 2), mounts `Disk volume` (door 3)
4. `Dockerfile` (exists) - boots Thruster and Puma; `db:prepare` runs; production reads Disk, `DB_HOST`, `SOLID_QUEUE_IN_PUMA`, and host `app.gutors.com.br`
5. out: `GET /up` is 200 on the public host; Active Storage writes under `/rails/storage` on the volume

```mermaid
flowchart LR
    CI["1. CI exists"] --> Deploy["2. Deploy door 4"]
    Deploy --> Kamal["3. Kamal door 1"]
    Kamal --> Dockerfile["4. Dockerfile exists"]
    Kamal --> PG["3. Postgres accessory door 2"]
    Kamal --> Vol["3. Disk volume door 3"]
    Dockerfile --> Up["5. GET /up exists"]
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | none - deploy does not rename a domain term |
| stored data | nothing to migrate - Active Storage tables already exist; production Disk root becomes the mounted volume |
| readers | coordinator and submitter screens that already read Active Storage blobs; `GET /up` |

Data: none - this feature adds no domain entity. New: nothing - read only.

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `GET /up` | none | health body | `200` | anyone |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| 1. Always-on VM + Kamal + GHCR | `config/deploy.yml` with `proxy.host: app.gutors.com.br`, `registry.server: ghcr.io`, SSH deploy; gem `kamal` in development; ADR-0017 | Scale-to-zero PaaS — operator asked for the existing EC2 then a VPS. ECS/Fargate/ECR — AWS-only control plane, rebuilt on the VPS move |
| 2. On-box Postgres 16, four databases | Kamal accessory `postgres:16`, port `127.0.0.1`, databases `ai_accounting_assistant_production`, `_cache`, `_queue`, `_cable`; app `DB_HOST` and `AI_ACCOUNTING_ASSISTANT_DATABASE_PASSWORD`; ADR-0018 | RDS — not portable to the VPS without a second topology |
| 3. Active Storage Disk on a named volume | production `config.active_storage.service = :local`; volume mounted at `/rails/storage`; ADR-0018 | S3 for this cut — operator chose the portable box. Ephemeral container disk — files vanish on the next deploy |
| 4. GitHub Actions deploy after CI on `main` | `.github/workflows/deploy.yml` on successful CI for `main`; GHCR push; `kamal deploy`; fail unless `GET https://app.gutors.com.br/up` is 200 | Deploy from a laptop only — operator asked for automatic publish. Build on the EC2 — contends with the Python app |

- Nothing else in this change is hard to reverse

## Criteria

### S1: Production process can boot and keep files (P1)

The production image and Rails production config can serve health and persist working files on the volume.

**Acceptance Criteria**

1. WHEN the production environment loads THEN Active Storage SHALL use service `:local`
2. WHEN the production database config is read THEN primary, cache, queue, and cable SHALL take host from `DB_HOST`
3. WHEN the production database config is read THEN those four databases SHALL be named `ai_accounting_assistant_production`, `ai_accounting_assistant_production_cache`, `ai_accounting_assistant_production_queue`, and `ai_accounting_assistant_production_cable`
4. WHEN the production image starts THEN it SHALL set `SOLID_QUEUE_IN_PUMA`
5. WHEN `GET /up` is requested THEN the app SHALL return `200`
6. WHILE production, `GET /up` SHALL be excluded from the SSL redirect
7. WHILE production, `config.hosts` SHALL include `app.gutors.com.br` and SHALL exclude `GET /up` from host authorization
8. WHEN Puma loads THEN `worker_timeout` SHALL be `300`

### S2: Kamal publishes the app on the VM (P1)

The deploy config names the public host, the registry, the volume, the database accessory, and a proxy timeout long enough for close-for-send.

**Acceptance Criteria**

9. WHEN the Kamal deploy config is read THEN the proxy host SHALL be `app.gutors.com.br`
10. WHEN the Kamal deploy config is read THEN the proxy response timeout SHALL be at least `300`
11. WHEN the Kamal deploy config is read THEN a volume SHALL mount at `/rails/storage`
12. WHEN the Kamal deploy config is read THEN an accessory SHALL use image `postgres:16`
13. WHEN the Kamal deploy config is read THEN the registry server SHALL be `ghcr.io`
14. WHEN the Gemfile is read THEN it SHALL declare gem `kamal`
15. IF the Kamal deploy config or the Kamal secrets file is read THEN those files SHALL contain no live secret values

### S3: Green main can publish (P1)

The deploy workflow runs only after CI succeeds on `main` and treats a failed public health check as a failed deploy.

**Acceptance Criteria**

16. WHEN the deploy workflow is read THEN it SHALL run after the CI workflow succeeds on `main`
17. WHEN the deploy workflow is read THEN it SHALL request the public health URL on `app.gutors.com.br` path `/up` and fail unless the status is `200`
18. IF the deploy workflow is read THEN it SHALL contain no live secret values

### S4: Operator can install, back up, and move (P1)

The runbook names the host, the coexistence check with the Python app, OAuth, backup, and the VPS cutover.

**Acceptance Criteria**

19. WHEN the deploy runbook is read THEN it SHALL name `app.gutors.com.br`
20. WHEN the deploy runbook is read THEN it SHALL include `ss -tlnp` and `docker ps` for the port inventory
21. WHEN the deploy runbook is read THEN it SHALL name the Google OAuth callback path `/auth/google_oauth2/callback` on host `app.gutors.com.br`
22. WHEN the deploy runbook is read THEN it SHALL name a Postgres dump and a copy of the `/rails/storage` volume as the backup
23. WHEN the deploy runbook is read THEN it SHALL name dump restore, volume copy, DNS, and the Kamal servers address as the VPS cutover

## Out of scope

| Excluded | Why |
| --- | --- |
| Performing the first live `kamal setup` or SSH to the EC2 | needs host secrets and an explicit deploy go-ahead |
| RDS, S3, ECS, Kubernetes, multi-region | operator chose the portable box |
| Moving or rewriting the Python app | coexistence only; Rails gets `app.gutors.com.br` |
| Scale-to-zero, Cloud Run, Fly | ADR-0017 |
| Changing product screens or close-for-send behaviour | deploy only |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Public host | `app.gutors.com.br` | user named this hostname | y |
| Data plane | Postgres and Disk volume on the same VM | user chose the portable box | y |
| Domain | operator already has a domain and can point DNS at the EC2 | user chose `have_domain` | y |
| VM today | Ubuntu, Docker and SSH already work; a Python app already runs there | user described the EC2 | y |
| Ports 80/443 | unknown until inventory; runbook covers free ports and an existing reverse proxy | user chose `unknown_ports` | y |
| Hostname use | `app.gutors.com.br` is only for this Rails app | user chose `new_host` | y |
| Registry | GHCR, not ECR | same image must pull on the VPS | y |
| First live deploy | not executed in this feature | rule 8: deploy needs an explicit go-ahead | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- Operator request to deploy on EC2 now and a VPS later - host, portable box, GitHub Actions
- [ADR-0017](../../../docs/adr/0017-always-on-vm-kamal.md) - always-on VM + Kamal
- [ADR-0018](../../../docs/adr/0018-on-box-postgres-and-disk-volume.md) - on-box Postgres and Disk volume
- Existing Dockerfile, GET /up, Puma timeout 300 - production image already in the repo
