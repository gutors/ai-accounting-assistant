# Production deploy

Always-on Ubuntu VM, Docker, Kamal, GHCR. First host: the existing EC2. Later host: a personal VPS. Public name: `app.gutors.com.br`. Decisions: [ADR-0017](adr/0017-always-on-vm-kamal.md), [ADR-0018](adr/0018-on-box-postgres-and-disk-volume.md).

A live `kamal setup` or `kamal deploy` needs an explicit go-ahead. This file is the runbook, not that go-ahead.

## What runs on the VM

- App container from `ghcr.io/gutors/ai-accounting-assistant`
- Postgres 16 accessory `ai-accounting-assistant-db` with databases `ai_accounting_assistant_production`, `_cache`, `_queue`, `_cable`
- Named volume `ai_accounting_assistant_storage` mounted at `/rails/storage`
- kamal-proxy on the public host, Let’s Encrypt when ports 80/443 are free

The container filesystem is ephemeral. Working files live on the volume. The A1 stays ciphertext in Postgres.

## Inventory the VM

The EC2 already runs a Python app. Do not take ports 80/443 until this inventory is done:

```sh
sudo ss -tlnp | grep -E ':80|:443|:5432'
docker ps
```

- If 80/443 are free, kamal-proxy binds them and issues the certificate for `app.gutors.com.br`.
- If nginx, Caddy, or the Python app already owns 80/443, boot kamal-proxy on internal ports (for example 8080/8443) and point the existing proxy at those ports for host `app.gutors.com.br` only. Leave the Python app running.
- If host port 5432 is taken, publish the Postgres accessory on another localhost port. The app reaches Postgres on the Docker network as `ai-accounting-assistant-db`.

SSH user in `config/deploy.yml` is `ubuntu`. Change it if the AMI uses another user. RAM: 2 GB is a tight floor with OCR, Rails, Postgres, and the Python app.

## DNS, firewall, Google

1. Point `app.gutors.com.br` (A, and AAAA if the VM has IPv6) at the VM public address.
2. Open TCP 22, 80, and 443.
3. In the Google OAuth web client, add redirect `https://app.gutors.com.br/auth/google_oauth2/callback`.
4. If the OAuth app is in testing, keep the coordinator Google account on the test-user list.

The app needs outbound HTTPS to Google and to SEFAZ (`www1.nfe.fazenda.gov.br`).

## Secrets

Never commit these. Put them in the GitHub Environment `production` and in the operator shell for a manual setup:

| Name | Role |
| --- | --- |
| `DEPLOY_HOST` | VM public address or DNS name Kamal SSHs to |
| `DEPLOY_SSH_PRIVATE_KEY` | Deploy-only private key; public half on the VM |
| `RAILS_MASTER_KEY` | Contents of `config/master.key` |
| `AI_ACCOUNTING_ASSISTANT_DATABASE_PASSWORD` | Postgres role password; accessory `POSTGRES_PASSWORD` uses the same value |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | Operator login and Drive writer client |
| `ADMINISTRATOR_EMAIL` | Opens `/administration` |
| `MAIL_FROM`, `SMTP_*` | Welcome and invite mail |
| `GOOGLE_DRIVE_REFRESH_TOKEN` | Package archive writer; close-for-send stays in-memory without it |
| `SEFAZ_WRAP_KEY` | Optional; blank skips A1 install and identified consulta |
| `KAMAL_REGISTRY_PASSWORD` | GHCR token; in Actions this is `GITHUB_TOKEN` |

`config/deploy.yml` reads `DEPLOY_HOST`. `.kamal/secrets` only references environment variables.

## First boot

On a machine with the repo, Docker, and the secrets exported:

```sh
bundle exec kamal setup
```

That installs the proxy, boots Postgres, builds or pulls the image, and starts the app. Confirm:

```sh
curl -fsS -o /dev/null -w "%{http_code}\n" https://app.gutors.com.br/up
```

The status must be `200`. Then sign in with Google.

If Active Storage cannot write `/rails/storage`, the named volume is owned by root. Fix ownership to uid 1000 (`rails` in the image) and redeploy.

GitHub Actions workflow `Deploy` runs after `CI` succeeds on `main`: build on the runner, push GHCR, `kamal deploy`, then the same public `/up` check.

## Backup

Off the VM, keep both:

- a Postgres dump (`pg_dump` of each of the four databases, or `pg_dumpall` for the accessory)
- a copy of the Docker volume that holds `/rails/storage`

Losing the VM disk without that pair loses statements, photos, and XML.

## Move to the VPS

1. Dump the four Postgres databases on the current VM and restore them on the VPS accessory.
2. Copy the storage volume contents to the VPS volume mounted at `/rails/storage`.
3. Point DNS for `app.gutors.com.br` at the VPS.
4. Set `DEPLOY_HOST` to the VPS address (`servers` in Kamal reads that value) and run `kamal setup` on the new host.
5. Confirm `GET /up` is `200`, then stop the Rails containers on the old VM. Leave the Python app alone.
