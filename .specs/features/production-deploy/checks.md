# Production deploy checks

Mutations: 3
Build: `bin/rubocop`; `bin/erb_lint --lint-all`
Plan: `.specs/features/production-deploy/plan.md`

23 checks in 4 slices · 4 one-way doors · 0 open, of which 0 block

## Checks

### S1 - Production process can boot and keep files

**C1** - Production Active Storage uses service `:local` (AC 1)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production Active Storage uses local Disk"`

**C2** - Production primary, cache, queue, and cable take host from `DB_HOST` (AC 2)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production databases take host from DB_HOST"`

**C3** - Production databases are named `ai_accounting_assistant_production`, `ai_accounting_assistant_production_cache`, `ai_accounting_assistant_production_queue`, and `ai_accounting_assistant_production_cable` (AC 3)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production databases keep the four production names"`

**C4** - The production image sets `SOLID_QUEUE_IN_PUMA` (AC 4)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production image sets SOLID_QUEUE_IN_PUMA"`

**C5** - `GET /up` returns `200` (AC 5)
Proof: `bin/rspec spec/requests/health_spec.rb -e "GET /up returns 200"`

**C6** - Production excludes `GET /up` from the SSL redirect (AC 6)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production excludes /up from the SSL redirect"`

**C7** - Production `config.hosts` includes `app.gutors.com.br` and excludes `GET /up` from host authorization (AC 7)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "production hosts allow app.gutors.com.br and exclude /up"`

**C8** - Puma `worker_timeout` is `300` (AC 8)
Proof: `bin/rspec spec/config/puma_spec.rb -e "worker_timeout is 300"`

### S2 - Kamal publishes the app on the VM

**C9** - Kamal proxy host is `app.gutors.com.br` (AC 9)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal proxy host is app.gutors.com.br"`

**C10** - Kamal proxy response timeout is at least `300` (AC 10)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal proxy response timeout is at least 300"`

**C11** - Kamal mounts a volume at `/rails/storage` (AC 11)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal mounts a volume at /rails/storage"`

**C12** - Kamal accessory uses image `postgres:16` (AC 12)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal accessory uses postgres 16"`

**C13** - Kamal registry server is `ghcr.io` (AC 13)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal registry server is ghcr.io"`

**C14** - Gemfile declares gem `kamal` (AC 14)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Gemfile declares kamal"`

**C15** - Kamal deploy config and secrets file contain no live secret values (AC 15)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal files contain no live secret values"`

### S3 - Green main can publish

**C16** - Deploy workflow runs after the CI workflow succeeds on `main` (AC 16)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow runs after CI succeeds on main"`

**C17** - Deploy workflow requests public `/up` on `app.gutors.com.br` and fails unless the status is `200` (AC 17)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow fails unless public /up is 200"`

**C18** - Deploy workflow contains no live secret values (AC 18)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow contains no live secret values"`

### S4 - Operator can install, back up, and move

**C19** - Deploy runbook names `app.gutors.com.br` (AC 19)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names app.gutors.com.br"`

**C20** - Deploy runbook includes `ss -tlnp` and `docker ps` (AC 20)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook inventories ports with ss and docker ps"`

**C21** - Deploy runbook names Google OAuth callback `/auth/google_oauth2/callback` on `app.gutors.com.br` (AC 21)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names the Google OAuth callback"`

**C22** - Deploy runbook names a Postgres dump and a copy of the `/rails/storage` volume as backup (AC 22)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names Postgres dump and storage volume backup"`

**C23** - Deploy runbook names dump restore, volume copy, DNS, and the Kamal servers address as the VPS cutover (AC 23)
Proof: `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names the VPS cutover steps"`

## Coverage

| Set (size) | Member -> proof | Unproven |
| --- | --- | --- |
| `GET /up` statuses (1) | 200 C5 | - |
| Landing door 1 Kamal + GHCR (3) | host C9 · registry C13 · gem C14 | - |
| Landing door 2 Postgres (3) | image C12 · host C2 · four names C3 | - |
| Landing door 3 Disk volume (2) | service C1 · mount C11 | - |
| Landing door 4 GitHub Actions (2) | after CI C16 · health C17 | - |
| production boot assemblies (3) | Active Storage C1 · image Solid Queue C4 · `/up` C5 | - |
| production database roles (4) | primary C3 · cache C3 · queue C3 · cable C3 | - |
| secret-bearing deploy files (3) | deploy.yml C15 · .kamal/secrets C15 · deploy workflow C18 | - |
| runbook operator steps (5) | host C19 · ports C20 · OAuth C21 · backup C22 · VPS C23 | - |

## Swept

- validation: C15, C18
- failure modes: C6, C10, C17
- idempotency: n/a - deploy replace is Kamal's rolling restart, not a product write
- authorization: C7
- concurrency: n/a - one VM, Kamal serializes deploys
- data lifecycle: C11, C22
- dependency failure: C17
- state transitions: n/a - no domain state
- observability: C5, C17

## Handoff

- **Settled mid-build:** none
- **Dispatched:** Verifier at `8a88363` returned FAIL; fixes closed at `8e879be`
- **Boundary:** C1-C23 closed at `8e879be`
- **Abandoned:** none
- **Walked:** n/a - no screen
