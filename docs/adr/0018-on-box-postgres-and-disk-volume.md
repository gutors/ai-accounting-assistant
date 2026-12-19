# On-box Postgres and a persistent Disk volume for working files

Working files were specified as an opaque object store because container disk is ephemeral. On an always-on VM the operator chose one box: PostgreSQL in Docker on that machine, and Active Storage Disk on a named volume mounted at `/rails/storage`. The container filesystem stays ephemeral; the volume and the Postgres data directory survive deploys.

## Status

accepted

## Considered options

- **Managed AWS data (RDS + S3) for the first host.** Rejected: the operator chose the portable box. RDS and S3 would be replaced or wrapped on the VPS.
- **S3 (or another object store) with Postgres on the VM.** Rejected for this cut: the operator chose Disk on the same machine. Active Storage can still swap Disk for S3 later without a second blob port.
- **Postgres 16 accessory on the VM, four databases (primary, cache, queue, cable), Active Storage `:local` on a named volume at `/rails/storage` (chosen).** Backup is a Postgres dump plus a copy of that volume, off the machine. Moving to the VPS is dump/restore, volume copy, DNS, and the new server address in Kamal.

## Consequences

- Production `config.active_storage.service` is `:local`. Development stays `:local` under `storage/`; test stays `:test` under `tmp/storage`.
- Drive remains the **package archive** only, at **close-for-send** / month-folder restore. It is not the working-file store.
- The A1 certificate stays ciphertext in Postgres (`SEFAZ_WRAP_KEY` in the process environment), not on the Disk volume.
- Losing the VM disk without an off-box backup loses statements, photos, and XML. The runbook names that backup.
- A later object-store brand is a new ADR, not a silent swap.
