# Review — AI residual match and document exception suggestions (#197)

**Verdict:** Request small fix pass (no blocking domain, auth, or data-integrity bugs; 2 real UI/CSS regressions introduced by the diff, 4 low-severity edge-case/code issues, and several mutation-test gaps).

## Scope & how it was checked

- **Base:** `94e061e` on branch `feat/v2-bloco-2` (commits `46fe3d9`, `7556f08`, `d4c46f9`, plus uncommitted `plan.md` review status line).
- **Sources checked:** user request (`.specs/features/ai-residual-suggestions/request.md`), approved plan (`.specs/features/ai-residual-suggestions/plan.md`), diff across all changed files, and every new/existing spec.
- **No code edited, no commits created, no dev DB touched.**
- **Automated checks run:**
  - `bin/rspec spec/models/assisted_suggestion_spec.rb spec/models/assisted_suggestion_reader_spec.rb spec/requests/assisted_suggestions_spec.rb spec/system/assisted_suggestions_spec.rb spec/models/suggestion_spec.rb spec/models/exception_suggestion_spec.rb` — 78 passed.
  - `bin/rspec spec/requests/matches_spec.rb spec/requests/matches_workspace_spec.rb spec/requests/month_matches_spec.rb spec/system/matches_workspace_spec.rb` — 119 passed.
  - `bin/rubocop && bin/erb_lint --lint-all` — 0 offenses.
- **Visual inspection:** rendered `GET /months/2026-08/matches` via a temporary Cuprite script in `RAILS_ENV=test` (cleaned up with `truncate_product_tables` in `ensure`; no captures exist for #197) at `1280x900` and `390x844` in both states (assisted match with `draft_observation`, and assisted `ExtraExceptionKind` with `"Preencher exceção"`). Horizontal overflow was 0 in all 4 views (`scrollWidth == innerWidth`).

## Request & acceptance criteria check

| Requirement | Status |
| --- | --- |
| Deterministic engine runs first; only residual payments/docs without strong match (`:equal`, `:format_2`) or deterministic `accountant_fee` go to AI | Implemented (`app/models/assisted_suggestion.rb:39-83`, `app/models/suggestion.rb:12-14`) |
| Proposals handle trade name vs. legal name, date proximity, `context_caption`, `1:1`, `1:N`, and `N:1` (rejecting `M:N`, duplicates, blank reason, out-of-scope IDs) | Implemented (`app/models/assisted_suggestion.rb:106-197`, `app/models/assisted_suggestion_reader.rb:17-28`) |
| Editable `draft_observation` persisted only when `sum(docs) < sum(payments)` (`nil` when `>=`) | Implemented (`app/models/assisted_suggestion.rb:185-187`, `346`, `app/views/matches/_workspace.html.erb:3-4, 65`) |
| Exception offers cover active `bank_fee`, active `accountant_fee`, and active org `ExtraExceptionKind`s (with name & justification); deterministic `accountant_fee` also respects `accountant_fee_exception_active?` | Implemented (`app/models/assisted_suggestion.rb:89-99, 199-231`, `app/models/exception_suggestion.rb:34`) |
| Zero auto-confirms, zero auto-exceptions; payments remain `missing_document?` until coordinator confirms | Implemented (`AssistedSuggestion` never writes `Match` or `Payment`; `applySuggestedException` only populates the form) |
| Short objective reason shown without `"assistente de IA"` copy; `"Preencher exceção"` quick-fill | Implemented (`app/views/matches/_workspace.html.erb:16-22`, `app/views/matches/show.html.erb:19`) |
| On-demand `"Buscar sugestões"` button persisting results so `GET` makes zero AI calls | Implemented (`POST /months/:year_month/assisted_suggestions`) |
| Graceful degradation when unconfigured, invalid URL, HTTP `429`/`500`, timeout, or malformed JSON; safe logging without secrets or financial data | Implemented (`app/models/assisted_suggestion_reader.rb:85-169`) |
| Stale assisted suggestions ignored on read when payment/doc is resolved or offer deactivated | Implemented (`app/models/assisted_suggestion.rb:266-389`) |
| Optional env vars documented in both READMEs | Implemented (`README.md:118-121`, `README.pt-BR.md:118-121`) |
| Out of scope respected (no auto-confirm/close, no `"Detalhes"` spreadsheet auto-fill, no prior-month history) | Respected |

## Problems found

### 1. [Medium — UI/CSS regression] Wrapping `.match-pending` broke `.match-pending ~ .month-account-filter` selectors and misaligned `"Buscar sugestões"`
- **Where:** `app/views/matches/show.html.erb:12-22` and `app/assets/tailwind/matches.css:1-2, 51`.
- **Evidence:** `<p class="match-pending">` was moved inside `<div class="flex flex-wrap items-center justify-between gap-3">`, so it is no longer a sibling of `<form class="month-account-filter">`. Measured in Cuprite (`1280x900` and `390x844`):
  - `.month-account-filter` `margin-top` regressed from `20px` to `36px`.
  - On mobile (`390x844`), `.month-account-filter select` lost `width: 100%` (`selectWidth: 272` inside `filterWidth: 350`).
  - On desktop (`1280x900`), `"Buscar sugestões"` sits 8px higher than `"2 pagamentos com documento faltante."` (`btnTop: 146.59`, `btnHeight: 42`, center `167.59` vs `pendingTop: 163.59`, `pendingHeight: 24`, center `175.59`) because `.match-pending` still carries `margin-top: 16px` inside the `items-center` flex row.
- **Fix direction:** Put the top margin (`16px`) on the wrapper row instead of `.match-pending`, and update the sibling selector in `matches.css` (e.g., give the wrapper a class and match `.match-pending-row ~ .month-account-filter`).

### 2. [Medium — UI spacing] `[data-suggestion-reason]` and `[data-exception-suggestion]` have zero horizontal and top padding inside `.match-sheet`
- **Where:** `app/views/matches/_workspace.html.erb:16-22`.
- **Evidence:** Both blocks use `mb-3` with no horizontal or top padding, while sibling `.match-heading` uses `padding: 9px 16px` and `.match-picker-row` uses `padding: 8px 16px 9px` (`app/assets/tailwind/matches.css:14-16`). In all 4 rendered screenshots (`1280x900` and `390x844`), `"Motivo: Marketplace corresponde à Loja Real"` and `"Sugestão de exceção: Estacionamento — Aluguel de vaga recorrente"` render flush against the top-left border of `Pagamentos em análise`, with no divider before the payment row.
- **Fix direction:** Match `.match-sheet` inner padding (e.g. `px-4 py-2 border-b border-rule` or a dedicated class in `matches.css`).

### 3. [Low — Code/copy] Dead ternary in `AssistedSuggestionsController#toast_message_for`
- **Where:** `app/controllers/assisted_suggestions_controller.rb:48`.
- **Evidence:** `exc_word = outcome.exception_count == 1 ? "de exceção" : "de exceção"` — both branches are identical, and `match_count: 0, exception_count: 1` renders `"0 sugestões de casamento e 1 de exceção atualizadas."` (functional, but awkward and dead code).

### 4. [Low — UX consistency] Closed-month 422 on `POST /months/:year_month/assisted_suggestions` renders `months/show` instead of `matches/show`
- **Where:** `app/views/matches/show.html.erb:17-20` and `app/controllers/assisted_suggestions_controller.rb:8-11`.
- **Evidence:** The `"Buscar sugestões"` form does not send `hidden_field_tag :screen, "matches"`, so if the month is closed in another tab, `render_after_month_mutate(month, Month::CLOSED)` returns 422 with `Month::CLOSED` but renders `months/show` instead of `matches/show`.

### 5. [Low — Consistency edge case] Weak-guess suppression of deterministic `accountant_fee` depends on unrelated `assisted_suggestions` rows
- **Where:** `app/models/assisted_suggestion.rb:39-40` vs `app/controllers/application_controller.rb:338-350`.
- **Evidence:** `Refresher#call` always calls `ExceptionSuggestion.assign(@organization, match_proposals: strong_matches)`, so a payment with deterministic `accountant_fee` and a weak `:lesser`/`:greater` guess is excluded as strong. On `GET`, `merged_suggestions_for_month` only passes `strong_matches` when `@month.assisted_suggestions.exists?`. If `"Buscar sugestões"` ran and persisted 0 assisted rows, reloading `GET` falls back to passing all deterministic matches (suppressing that `accountant_fee`), whereas if an unrelated payment received 1 assisted row, that `accountant_fee` appears. (Note: this gate intentionally preserves criterion 11 when no assisted suggestions exist.)

### 6. [Low — Parsing edge case] `strict_int_array` silently strips invalid items from corrupted ID arrays
- **Where:** `app/models/assisted_suggestion_reader.rb:205-209`.
- **Evidence:** If the provider returns `payment_ids: [10, "bad"]` or `[10, -1]`, `filter_map` drops the bad item and returns `[10]`, silently turning a corrupted proposal into a valid `1:1` suggestion instead of rejecting it.

## Rule-by-rule test mutation review

All 197 run specs pass, and every criterion has at least one direct spec. However, the following mutations would survive the current test suite:

- **Criterion 1 (`spec/models/assisted_suggestion_spec.rb:26-48`):**
  - Changing `Suggestion#strong?` to `rank == :equal` (dropping `:format_2` 2:1 exact matches) would still pass — no `format_2` match is planted.
  - Only `:lesser` is planted, not `:greater`.
  - The spec never asserts that `payload[:documents]` excludes the strongly matched `supporting_document` (removing `taken[doc.id]` rejection in `residual_unmatched_documents` would still pass).
- **Criterion 2 (`spec/models/assisted_suggestion_spec.rb:50-120`):**
  - Removing the `claimed_docs[id]` check in `sanitize_match` would still pass — only duplicate `payment_id` is tested.
  - `reason` truncation at `240` chars, empty ID arrays, already-matched IDs, strong-covered IDs returned by the reader, and other-month IDs are not directly asserted.
- **Criterion 3 (`spec/models/assisted_suggestion_spec.rb:122-149`):**
  - Changing `sum_docs < sum_payments` to `<=` would still pass — the second case (`p_eq` 15500 vs `d_eq` 16000) tests `sum_docs > sum_payments`, not equality (a `1:N` residual exact sum wasn't tested).
  - `draft_observation` truncation at `2000` chars is not asserted.
- **Criterion 4 (`spec/models/assisted_suggestion_spec.rb:151-225`):**
  - Active `bank_fee` acceptance, active/inactive `accountant_fee`, simultaneous `exception_kind` + `extra_exception_kind_id`, and duplicate exception proposals for the same `payment_id` are not asserted.
- **Criterion 5 (`spec/models/assisted_suggestion_spec.rb:227-250`, `spec/models/assisted_suggestion_reader_spec.rb`):**
  - On `unavailable!`, the model spec checks `outcome.status == :unavailable` but does not assert that previously stored `assisted_suggestions` rows remain intact.
  - `assisted_suggestion_reader_spec.rb:85` sets `"AI_SUGGESTION_TIMEOUT_SECONDS" => "99"` but `stub_http` does not assert `open_timeout=` / `read_timeout=` were clamped to `60` (only the lower clamp `0 -> 1` is asserted).
  - Non-HTTP scheme (`ftp://`), hostless URL (`https://`), and non-Hash inner JSON content (only the outer envelope `"[1,2,3]"` is tested) are not asserted.
- **Criterion 6 (`spec/models/assisted_suggestion_spec.rb:252-289`):**
  - Matching only the document (with `p_match` still unmatched), marking `p_exc` as an exception (with `extra` still active), deactivating `bank_fee`/`accountant_fee`, suppressing a weak deterministic match with an assisted match, and merge ordering (strong -> assisted -> weak) are not directly asserted.
- **Criteria 7–10 (`spec/requests/assisted_suggestions_spec.rb`, `spec/system/assisted_suggestions_spec.rb`):**
  - `POST` on an unconfirmed month (`404`), `POST` when reader is `Unavailable` (`302` + error toast), `nothing_pending`, and 0-result responses are not tested at the HTTP boundary.
  - Hiding `"Buscar sugestões"` when the month is closed or has 0 missing payments is not asserted.
  - Request/system specs only exercise `1:1` assisted matches and `ExtraExceptionKind` quick-fill (`data-extra-id`), not `1:N`/`N:1` checkbox pre-selection or `bank_fee`/`accountant_fee` quick-fill (`data-kind`).

*(Pre-existing note outside #197's diff: `"Nenhum documento selecionado."` on the right column of `.match-sheet` also lacks horizontal padding, and the confirmed-matches table scrolls horizontally inside `.match-table-scroll` on mobile.)*
