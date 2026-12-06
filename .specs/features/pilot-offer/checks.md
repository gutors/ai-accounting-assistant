# Public pilot offer checks

Mutations: 3
Build: `bin/rubocop`; `bin/erb_lint --lint-all`
Plan: `.specs/features/pilot-offer/plan.md`

## Checks

### S1 - Inspect and discuss the offer

**C1** - Public offer explains pilot terms and both invitations open the agreed WhatsApp conversation (AC 1)
Proof: `bin/rspec spec/requests/pilot_offer_spec.rb -e "offers an assisted close"`

**C2** - Synthetic payment, supporting notes, spreadsheet row, video and ZIP are publicly available (AC 2)
Proof: `bin/rspec spec/requests/pilot_offer_spec.rb -e "shows the sample delivery"`

**C3** - The process, 15-minute conversation, roles and four answers qualify the pilot (AC 3)
Proof: `bin/rspec spec/requests/pilot_offer_spec.rb -e "explains qualification"`

**C4** - Prospecting instructions connect the page to interviews, pilots and paid retention (AC 4)
Proof: `bin/rspec spec/requests/pilot_offer_spec.rb -e "connects prospecting"`

## Coverage

| Set (size) | Member -> proof | Unproven |
| --- | --- | --- |
| GET /piloto.html (1) | 200 C1 | - |
| demo assets (2) | video C2 · package C2 | - |
| funnel (3) | interviews C4 · dates C4 · paid use C4 | - |

## Swept

- validation: C1
- failure modes: C2
- idempotency: n/a - static reads
- authorization: C1, C2
- concurrency: n/a - no writes
- data lifecycle: n/a - synthetic sample
- dependency failure: C2
- state transitions: n/a - no persisted state
- observability: C4

## Handoff

- **Settled mid-build:** Local only. The user supplied the public WhatsApp number.
- **Dispatched:** Fresh tlc-verifier scheduled for the committed offer after proofs.
- **Boundary:** public offer and prospecting guide
- **Abandoned:** none
- **Walked:** Opened the local offer in the in-app browser; inspected the offer and sample at mobile and desktop viewport sizes.
