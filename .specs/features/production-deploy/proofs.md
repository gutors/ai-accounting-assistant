# production-deploy proofs

**HEAD**: 2d22c19
**Tree**: clean
**Result**: 25 pass, 0 fail; mutations 3 killed, 0 not

| Check | Proof | Ran | Passed | Result |
| --- | --- | --- | --- | --- |
| C1 | `bin/rspec spec/config/production_deploy_spec.rb -e "production Active Storage uses local Disk"` | count unknown | - | pass |
| C2 | `bin/rspec spec/config/production_deploy_spec.rb -e "production databases take host from DB_HOST"` | count unknown | - | pass |
| C3 | `bin/rspec spec/config/production_deploy_spec.rb -e "production databases keep the four production names"` | count unknown | - | pass |
| C4 | `bin/rspec spec/config/production_deploy_spec.rb -e "production image sets SOLID_QUEUE_IN_PUMA"` | count unknown | - | pass |
| C5 | `bin/rspec spec/requests/health_spec.rb -e "GET /up returns 200"` | count unknown | - | pass |
| C6 | `bin/rspec spec/config/production_deploy_spec.rb -e "production excludes /up from the SSL redirect"` | count unknown | - | pass |
| C7 | `bin/rspec spec/config/production_deploy_spec.rb -e "production hosts allow app.gutors.com.br and exclude /up"` | count unknown | - | pass |
| C8 | `bin/rspec spec/config/puma_spec.rb -e "worker_timeout is 300"` | count unknown | - | pass |
| C9 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal proxy host is app.gutors.com.br"` | count unknown | - | pass |
| C10 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal proxy response timeout is at least 300"` | count unknown | - | pass |
| C11 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal mounts a volume at /rails/storage"` | count unknown | - | pass |
| C12 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal accessory uses postgres 16"` | count unknown | - | pass |
| C13 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal registry server is ghcr.io"` | count unknown | - | pass |
| C14 | `bin/rspec spec/config/production_deploy_spec.rb -e "Gemfile declares kamal"` | count unknown | - | pass |
| C15 | `bin/rspec spec/config/production_deploy_spec.rb -e "Kamal files contain no live secret values"` | count unknown | - | pass |
| C16 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow runs after CI succeeds on main"` | count unknown | - | pass |
| C17 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow fails unless public /up is 200"` | count unknown | - | pass |
| C18 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy workflow contains no live secret values"` | count unknown | - | pass |
| C19 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names app.gutors.com.br"` | count unknown | - | pass |
| C20 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook inventories ports with ss and docker ps"` | count unknown | - | pass |
| C21 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names the Google OAuth callback"` | count unknown | - | pass |
| C22 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names Postgres dump and storage volume back` | count unknown | - | pass |
| C23 | `bin/rspec spec/config/production_deploy_spec.rb -e "deploy runbook names the VPS cutover steps"` | count unknown | - | pass |
| Build | `bin/rubocop` | - | - | pass |
| Build | `bin/erb_lint --lint-all` | - | - | pass |

## Mutations

| Mutation | Location | Killed |
| --- | --- | --- |
| Active Storage service local -> amazon | `config/environments/production.rb:33` | yes |
| cache host DB_HOST -> localhost | `config/database.yml:96` | yes |
| proxy response timeout 300 -> 299 | `config/deploy.yml:18` | yes |
