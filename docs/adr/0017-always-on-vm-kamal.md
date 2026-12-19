# Always-on VM with Kamal instead of a scale-to-zero container

Platform v1 locked deploy as a container that sleeps when idle (Cloud Run, Fly, or similar). The operator now runs the app on an existing AWS EC2 instance and later on a personal VPS. Those hosts stay up. The portable unit is a Docker image deployed over SSH with Kamal, not a sleeping PaaS.

## Status

accepted

## Considered options

- **Keep scale-to-zero (Cloud Run, Fly, …).** Rejected: the operator asked to run on the EC2 they already have, then on their own VPS. A sleeping container is a different runtime and cost model.
- **AWS-only compute (ECS, Fargate, Elastic Beanstalk, a hand-built AMI).** Rejected: the next host is a VPS. An AWS-only control plane would be rebuilt on the move.
- **Always-on Ubuntu VM, one Rails process in Docker, Kamal over SSH, image on GHCR (chosen).** The same `config/deploy.yml` points at EC2 now and at the VPS later. Host brand stays free (EC2 or any Ubuntu VM). Request timeout stays in minutes for **close-for-send**.

## Consequences

- `AGENTS.md`, `README.md`, and `README.pt-BR.md` describe an always-on VM, not a sleeping container.
- Kamal and `config/deploy.yml` are part of the app. The earlier “skip Kamal” spec is superseded.
- The public host for this cut is `app.gutors.com.br`. TLS is Let’s Encrypt on kamal-proxy, or the existing reverse proxy on the VM when ports 80/443 are already taken.
- GitHub Actions builds the image on the runner, pushes GHCR, and runs `kamal deploy`. The first `kamal setup` may be manual. A live deploy still needs an explicit go-ahead.
- A future reader should not put the app back on scale-to-zero, Lambda, or an AWS-only orchestrator without reopening platform.
