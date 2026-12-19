# Production deploy verification

**Verdict**: PASS after fixes
**Mutations**: 3 - probed C1, C2, C10
**Proofs**: `proofs.md` at 8e879be
**Verifier**: independent sub-agent (author != verifier)

## Findings

| Finding | Evidence | Fix | Closed |
| --- | --- | --- | --- |
| Cache (and likewise queue or cable) can leave `DB_HOST` and C2 stays green | mutation `cache host DB_HOST -> localhost` not killed; `spec/config/production_deploy_spec.rb:18` asserts `scan(...).size >= 1` | assert primary, cache, queue, and cable each take host from `DB_HOST` | `8e879be` |
| C7 can pass from the SSL `/up` exclude alone | `spec/config/production_deploy_spec.rb:48` — `include('request.path == "/up"')` also matches `config.ssl_options` on line 31 of `production.rb` | assert `config.host_authorization` excludes `GET /up` on its own | `8e879be` |
| C17 asserts the digits `200` appear, not that a non-200 fails the deploy | `spec/config/production_deploy_spec.rb:97-98` — `include("https://app.gutors.com.br/up")` and `include("200")` | assert the workflow fails unless the public `/up` status is `200` | `8e879be` |
| C4 asserts the token exists, not that the image sets it | `spec/config/production_deploy_spec.rb:32` — `match(/SOLID_QUEUE_IN_PUMA/)` | assert the production image sets `SOLID_QUEUE_IN_PUMA` | `8e879be` |
| C11 asserts the path string exists, not that a volume is mounted there | `spec/config/production_deploy_spec.rb:62` — `include("/rails/storage")` | assert a Kamal volume mounts at `/rails/storage` | `8e879be` |

Own examples at HEAD: production YAML with unnamed `DB_HOST=pg-box.internal` gave that host on primary, cache, queue, and cable; `GET /up?ready=1` returned 200. Those rules held. No binding capture.

Closure: the strengthened proofs passed at `8e879be`, including all three mutations.
