# pilot-offer proofs

**HEAD**: c50a492
**Tree**: clean
**Result**: 6 pass, 0 fail; mutations 3 killed, 0 not

| Check | Proof | Ran | Passed | Result |
| --- | --- | --- | --- | --- |
| C1 | `bin/rspec spec/requests/pilot_offer_spec.rb -e "offers an assisted close"` | count unknown | - | pass |
| C2 | `bin/rspec spec/requests/pilot_offer_spec.rb -e "shows the sample delivery"` | count unknown | - | pass |
| C3 | `bin/rspec spec/requests/pilot_offer_spec.rb -e "explains qualification"` | count unknown | - | pass |
| C4 | `bin/rspec spec/requests/pilot_offer_spec.rb -e "connects prospecting"` | count unknown | - | pass |
| Build | `bin/rubocop` | - | - | pass |
| Build | `bin/erb_lint --lint-all` | - | - | pass |

## Mutations

| Mutation | Location | Killed |
| --- | --- | --- |
| incorrect continuation price | `public/piloto.html:18` | yes |
| missing document guard | `public/piloto.html:57` | yes |
| pilot target reduced | `docs/piloto-comercial/README.md:44` | yes |
