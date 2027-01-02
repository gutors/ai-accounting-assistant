# AI-assisted residual match and document exception suggestions

**Approved**: 2027-01-02 - user: "Aprovo"
**Settled mid-build:** none
**Review:** sent at d4c46f9
**Fix pass:** done - fixed .match-pending-row CSS/alignment regression, added .match-suggestion-note padding, cleaned toast_message_for ternary/copy, added hidden screen=matches on closed-month 422, rejected corrupted ID arrays in strict_int_array, and closed key test-mutation gaps

## Problem

Today, `Suggestion` only proposes exact-amount 1:1 or 2:1 matches (plus weak `:greater`/`:lesser` guesses) using literal substring comparison (`name_hit?`), ignoring date proximity, `context_caption`, trade name vs. legal name differences, and one payment covering multiple loose supporting documents. Meanwhile, `ExceptionSuggestion` only detects `accountant_fee` by literal PIX key or CPF/CNPJ substring, leaving `bank_fee` and organization `ExtraExceptionKind`s to manual marking on every monthly close. Coordinators pay that reconciliation cost manually on every month's residual payments. Evidence: `app/models/suggestion.rb`, `app/models/exception_suggestion.rb`, `app/views/matches/_workspace.html.erb`, and GitHub issue #197.

When this ships, coordinators can click a discreet `"Buscar sugestões"` button on `Casar pagamentos` to run a second-layer assisted pass solely over payments and documents not strongly resolved by the deterministic engine, receiving persisted match proposals (`1:1`, `1:N`, `N:1` with short objective reasons and editable `draft_observation` on lesser sums) and exception proposals across `bank_fee`, `accountant_fee`, and active `ExtraExceptionKind`s (with a `"Preencher exceção"` quick-fill button), while never auto-confirming anything and degrading cleanly to deterministic-only behavior when unconfigured or failing.

## Shape

Reuses `Suggestion`, `ExceptionSuggestion`, `Match`, `Payment`, `SupportingDocument`, `ExtraExceptionKind`, `ApplicationController` (`load_matches_page`), `MatchesController`, `matches/show.html.erb`, `matches/_workspace.html.erb`, and `month_match_controller.js` instead of duplicating reconciliation, matching, or exception confirmation flows. All deterministic-vs-residual splitting, proposal sanitization, active-offer filtering, stale pruning, and HTTP provider error handling run in Ruby models covered by RSpec model and request specs, never in ERB views.

1. Coordinator clicks `"Buscar sugestões"` (`POST /months/:year_month/assisted_suggestions`) -> `AssistedSuggestionsController` (new) -> `AssistedSuggestion` (door 1)
2. `AssistedSuggestion` (door 1) runs `Suggestion` (exists) and `ExceptionSuggestion` (exists) first, keeps strong deterministic proposals (`:equal`, `:format_2`, deterministic `accountant_fee`), and collects only residual missing payments of `Month` and residual unmatched `SupportingDocument`s (including `context_caption`) plus active exception offers (`bank_fee`, `accountant_fee`, active `ExtraExceptionKind`s)
3. `AssistedSuggestion` (door 1) invokes `AssistedSuggestionReader` (door 2), which calls the configured OpenAI-compatible endpoint via Ruby `Net::HTTP` (or returns `Unavailable` when unconfigured, timed out, or errored)
4. `AssistedSuggestion` (door 1) validates and sanitizes every match (`1:N` or `N:1` only, disjoint residual IDs, `draft_observation` only when `sum(docs) < sum(payments)`) and exception (active org offer only, disjoint residual payment), replaces `month.assisted_suggestions` atomically without confirming any `Match` or marking any `Payment`, and redirects to `/months/:year_month/matches` with a status toast
5. On `GET /months/:year_month/matches`, `MatchesController` (exists) merges strong deterministic proposals first, valid non-stale `AssistedSuggestion` rows second, and weak deterministic guesses (`:greater`/`:lesser`) last; `matches/_workspace.html.erb` (exists) renders the short objective reason (without AI jargon), pre-fills editable `draft_observation` on lesser-sum matches, and renders a `"Preencher exceção"` button handled by `month_match_controller.js` (exists)

```mermaid
sequenceDiagram
    participant U as Coordinator
    participant ASC as AssistedSuggestionsController
    participant AS as AssistedSuggestion
    participant DET as Suggestion / ExceptionSuggestion
    participant ASR as AssistedSuggestionReader
    participant MC as MatchesController
    participant MW as matches/_workspace.html.erb / month_match_controller.js
    U->>ASC: 1. POST /months/:year_month/assisted_suggestions
    ASC->>AS: 1. refresh_for(month)
    AS->>DET: 2. run deterministic engine first (keep strong only)
    DET-->>AS: 2. residual payments, residual docs, active exception offers
    AS->>ASR: 3. suggest(payload)
    ASR-->>AS: 3. Result (matches & exceptions) or Unavailable
    AS-->>ASC: 4. persist valid sanitized rows atomically (0 auto-confirms)
    ASC-->>U: 4. 302 /months/:year_month/matches with toast
    U->>MC: 5. GET /months/:year_month/matches
    MC->>DET: 5. merge strong -> AssistedSuggestion -> weak guesses
    MC-->>MW: 5. render reason, editable draft_observation & Preencher exceção
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | `Suggestion` exposes `rank`, `strong?`, `reason`, and `draft_observation`; `ExceptionSuggestion` supports `bank_fee`, `accountant_fee`, and `extra_exception_kind_id` with `label` and `reason`. Neither confirms matches nor marks exceptions automatically |
| stored data | New `assisted_suggestions` table (door 1); no backfill required on existing tables |
| readers | `ApplicationController#load_matches_page` (`suggestions_on_month`, `exception_suggestions_on_month`), `matches/show.html.erb`, `matches/_workspace.html.erb`, `month_match_controller.js` |

```mermaid
erDiagram
    Organization ||--o{ Month : "owns"
    Organization ||--o{ ExtraExceptionKind : "defines"
    Month ||--o{ AssistedSuggestion : "stores"
    ExtraExceptionKind |o--o{ AssistedSuggestion : "referenced by"
    Month ||--o{ Payment : "contains"
    Organization ||--o{ SupportingDocument : "owns"
```

New: `AssistedSuggestion` belonging to `Month` with optional FK to `ExtraExceptionKind` (`on_delete: :nullify`) (door 1).

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `POST /months/:year_month/assisted_suggestions` | optional `bank_account_id` | redirect to `/months/:year_month/matches` (preserving `bank_account_id` if present) with toast | `302`, `422` (`Mês fechado`), `302` `/login`, `404` | focused coordinator on open month with visible movements; unsigned `302` `/login`; submitter or other org `404` |
| `GET /months/:year_month/matches` | existing params (`bank_account_id`) | existing matches page, now displaying `"Buscar sugestões"` button when open with missing payments, short suggestion reason, pre-filled editable `draft_observation`, and `"Preencher exceção"` quick-fill | `200`, `302` `/login`, `404` | focused coordinator on month with visible movements; unsigned `302` `/login`; submitter or other org `404` |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| `assisted_suggestions` table | `month_id` (bigint FK NOT NULL indexed), `suggestion_type` (string NOT NULL: `"match"` or `"exception"`), `payment_ids` (`bigint[]` NOT NULL default `[]`), `supporting_document_ids` (`bigint[]` NOT NULL default `[]`), `exception_kind` (string nullable), `extra_exception_kind_id` (bigint nullable FK `on_delete: :nullify`), `reason` (string NOT NULL), `draft_observation` (text nullable), timestamps | Calling AI synchronously on every `GET /months/:year_month/matches` (slow page loads, repeated API spend on reload) or storing only in Rails cache (lost on restart, not reusable by `#200`) |
| Provider-agnostic `AssistedSuggestionReader` port + OpenAI-compatible HTTP adapter | `MatchProposal = Data.define(:payment_ids, :supporting_document_ids, :reason, :draft_observation)`, `ExceptionProposal = Data.define(:payment_id, :exception_kind, :extra_exception_kind_id, :reason)`, `Result = Data.define(:matches, :exceptions)`, `Unavailable = Data.define`, `.current` / `.current=` / `.reset!` (`Fake` in tests). Env resolution: `AI_API_KEY \|\| AI_VISION_API_KEY`, `AI_BASE_URL \|\| AI_VISION_BASE_URL \|\| "https://api.openai.com/v1"`, `AI_SUGGESTION_MODEL \|\| AI_VISION_MODEL \|\| "gpt-4o-mini"`, `AI_SUGGESTION_TIMEOUT_SECONDS \|\| AI_VISION_TIMEOUT_SECONDS \|\| 20` (clamped `1..60`). Ruby stdlib `Net::HTTP` + `JSON`, `response_format: { type: "json_object" }`, HTTP(S) URI guard, safe JSON envelope parsing, and safe logging without secrets or financial payloads | Adding a single-vendor SDK gem before the final provider is chosen, or duplicating provider env vars independently of `#195` |

- Nothing else in this change is hard to reverse

## Criteria

### S1: `AssistedSuggestion` persistence, `AssistedSuggestionReader` port/HTTP client, and residual suggestion engine (P1)

Deterministic strong proposals always run first and stay excluded from the residual pool; `AssistedSuggestion.refresh_for(month)` validates and persists valid assisted matches and exceptions without ever confirming a match or marking an exception, degrades cleanly on provider failure, and ignores stale rows on read.

**Acceptance Criteria**

1. WHEN `AssistedSuggestion.refresh_for(month)` runs THEN `Suggestion` and `ExceptionSuggestion` SHALL run first, keeping only strong deterministic matches (`:equal`, `:format_2`) and deterministic `accountant_fee` exceptions out of the residual pool sent to `AssistedSuggestionReader`; payments with only weak `:greater`/`:lesser` deterministic guesses or no proposal SHALL be sent in the residual pool along with unmatched documents (including `context_caption`)
   - exact `1:1` or `2:1` matched payment → excluded from payload; `:lesser`/`:greater` payment → included in payload; document with `context_caption` → `context_caption` included in payload
2. WHEN `AssistedSuggestionReader` returns match proposals THEN `AssistedSuggestion.refresh_for(month)` SHALL persist valid `1:1`, `1:N`, and `N:1` proposals over residual IDs with trimmed non-blank `reason` (`<= 240` chars) AND SHALL drop invalid proposals
   - `1` payment + `3` loose docs → accepted; `2` payments + `1` doc → accepted; `2` payments + `2` docs (`M:N`) → dropped; empty IDs or blank `reason` → dropped; already-matched/other-org/other-month payment or strong-covered ID → dropped; duplicate payment/doc ID across two proposals → second dropped
3. WHEN an assisted match's documents sum to less than its payment(s) THEN `AssistedSuggestion.refresh_for(month)` SHALL persist `draft_observation` (trimmed, up to `2000` chars); WHEN documents sum >= payment(s) THEN `draft_observation` SHALL be stored as `nil`
   - payment `20000`, docs `15000`, `draft_observation: "Sinal pago por fora"` → stored; payment `15000`, docs `15000`, `draft_observation: "desnecessario"` → stored as `nil`
4. WHEN `AssistedSuggestionReader` returns exception proposals THEN `AssistedSuggestion.refresh_for(month)` SHALL pass active exception offers (`bank_fee`, `accountant_fee`, and active `ExtraExceptionKind`s with `name` and `justification`) to the reader, accept only active offers belonging to `month.organization` on residual payments not already claimed by a match proposal, and drop inactive/foreign/conflicting proposals
   - `bank_fee` when `bank_fee_exception_active? == false` → dropped; active org `ExtraExceptionKind` → accepted; inactive or other-org `ExtraExceptionKind` → dropped; payment already used by an accepted match proposal → exception dropped
5. WHEN `AssistedSuggestion.refresh_for(month)` completes THEN it SHALL create `0` `Match` rows and mark `0` `Payment` exceptions (`missing_document?` stays `true`); IF API key is blank, base URL is invalid (non-HTTP/HTTPS or missing host), or HTTP returns `429`/`500`/timeout/malformed JSON/non-Hash envelope THEN `AssistedSuggestionReader::HttpClient` SHALL return `Unavailable` without raising, preserve existing deterministic behavior, and log safely without secrets or financial data
6. WHEN a payment is matched/marked, a document is matched, or an exception offer is deactivated after `AssistedSuggestion` rows were stored THEN loading suggestions for the month SHALL ignore those stale assisted suggestions automatically

### S2: On-demand `POST /months/:year_month/assisted_suggestions` endpoint and `Casar pagamentos` workspace UI (P1)

Coordinators trigger assisted suggestions on demand from `Casar pagamentos`, review concise reasons and editable observation drafts without AI jargon, and quick-fill exception suggestions before explicitly confirming.

**Acceptance Criteria**

7. WHEN a coordinator POSTs `/months/:year_month/assisted_suggestions` on an open month with confirmed accounts THEN the system SHALL run `AssistedSuggestion.refresh_for(month)` and redirect `302` to `/months/:year_month/matches` (preserving `bank_account_id` when sent) with an objective status toast; closed month SHALL respond `422` (`Mês fechado`); submitter or other org SHALL receive `404`; unsigned SHALL redirect `302` `/login`
8. WHEN a coordinator opens `GET /months/:year_month/matches` on an open month with missing payments THEN the page SHALL display the `"Buscar sugestões"` button, contain zero `"assistente de IA"` copy, and SHALL NOT call `AssistedSuggestionReader` during `GET`
9. WHEN the current payment in `matches/_workspace.html.erb` has an assisted match suggestion THEN the workspace SHALL pre-select its payment(s) and document(s), display its short objective reason (`data-suggestion-reason`), AND WHEN `draft_observation` is present SHALL pre-fill `#observation_match` (editable) and open `<details class="match-observation">`; submitting `"Confirmar casamento"` confirms the match with the coordinator's reviewed observation
10. WHEN the current payment has an exception suggestion (deterministic `accountant_fee` or assisted `bank_fee` / `accountant_fee` / active `ExtraExceptionKind`) THEN the workspace SHALL display the suggested exception name and short reason (when present) plus a `"Preencher exceção"` button that populates the form's exception selection via `month_match_controller.js` without submitting so the coordinator reviews and clicks `"Marcar exceção"`
11. WHEN no assisted suggestions exist (or `AssistedSuggestionReader` returns `Unavailable`) THEN `GET /months/:year_month/matches` SHALL continue presenting deterministic suggestions (including `:greater`/`:lesser` fallback) unchanged

### S3: Documentation and desktop/mobile browser verification (P1)

Optional environment variables are documented in both READMEs and the updated `Casar pagamentos` screen stays clean at desktop and mobile widths.

**Acceptance Criteria**

12. `README.md` and `README.pt-BR.md` SHALL document `AI_API_KEY`, `AI_BASE_URL`, `AI_SUGGESTION_MODEL`, and `AI_SUGGESTION_TIMEOUT_SECONDS` as optional variables, noting fallback to `AI_VISION_*` and deterministic-only degradation when unset
13. WHEN `GET /months/:year_month/matches` (showing `"Buscar sugestões"`, assisted match reason with open `Observação do casamento` draft, and assisted exception suggestion with `"Preencher exceção"`) is rendered at desktop (`1280x900`) and mobile (`390x844`) THEN all layouts SHALL have zero horizontal overflow (`scrollWidth <= innerWidth`)

## Out of scope

| Excluded | Why |
| --- | --- |
| Automatic match confirmation, automatic exception marking, or closing a month without coordinator action | Explicitly excluded by issue #197 |
| Historical memory from previous closed months | Deferred to `#202` per user decision |
| 3-block AI monthly review and Pix receipt triage | Next feature (`#200`) in Bloco 2 |
| Auto-filling the `"Detalhes"` column in `SummarySpreadsheet` | Explicitly excluded by issue #197 pending pilot accountant validation |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Trigger mode for assisted suggestions | On-demand discreet button (`"Buscar sugestões"`) persisting results for the month | Keeps `GET /months/:year_month/matches` fast and avoids repeated AI calls on reload | y |
| Strong deterministic boundary | Only `:equal` (`1:1`), `:format_2` (`2:1`), and deterministic `accountant_fee` count as strong; weak `:greater`/`:lesser` go to residual pool | Lets the assisted pass improve fuzzy/partial cases while preserving exact deterministic matches | y |
| Exception suggestion interaction | Show suggested type + short reason with `"Preencher exceção"` quick-fill button (coordinator reviews and confirms) | Preserves explicit coordinator confirmation without surprising pre-selected exceptions | y |
| Historical context from prior months | Deferred to `#202` | Keeps `#197` focused on current month pending payments, unmatched docs (with `context_caption`), accountant info, and active exception offers | y |
| AI provider env configuration | Reuse OpenAI-compatible env vars (`AI_API_KEY \|\| AI_VISION_API_KEY`, `AI_BASE_URL \|\| AI_VISION_BASE_URL`, `AI_SUGGESTION_MODEL \|\| AI_VISION_MODEL`, `AI_SUGGESTION_TIMEOUT_SECONDS \|\| AI_VISION_TIMEOUT_SECONDS`) | Single credential configuration across `#195` and `#197` while remaining provider-agnostic | y |
| Max length of short `reason` text | `240` characters (trimmed/truncated) | Keeps each suggestion's reason concise (1–2 lines) inside `matches/_workspace.html.erb` | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- GitHub issue #197 ("Sugestões assistidas por IA para casamentos residuais e exceções documentais") - binding - scope, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
