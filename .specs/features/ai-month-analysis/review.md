# Review — Monthly AI analysis: Pix proof triage and 3-block review (`#200`)

**Branch:** `feat/v2-bloco-2` (commits `7b22d35`, `ba13d9f`, `60f368d` after `ab67fed`)
**Spec:** `.specs/features/ai-month-analysis/plan.md` & `.specs/features/ai-month-analysis/request.md`
**Design captures:** none
**Verdict:** **Needs minor fixes** (core feature and UI work cleanly; 2 edge-case bugs and several material test gaps should be addressed before merging)

## Checks run

- `bin/rspec spec/jobs/month_analysis_job_spec.rb spec/models/month_analysis_spec.rb spec/requests/month_analyses_spec.rb spec/system/month_analyses_spec.rb` — `15 passed (3.08s)`
- `bin/rspec spec/models/assisted_suggestion_spec.rb spec/models/assisted_suggestion_reader_spec.rb spec/models/vision_document_reader_spec.rb spec/requests/supporting_documents_spec.rb` — `148 passed (5.17s)`
- `bin/rubocop && bin/erb_lint --lint-all` — `316 files inspected, no offenses detected`; `No errors were found in ERB files`
- **Live browser inspection** (throwaway PostgreSQL database `ai_accounting_assistant_review_200`, seeded with Bloco 1/2/3, Pix triage, `queued`, and `failed` states; server on `127.0.0.1:3016`, stopped afterward, blobs purged, throwaway DB dropped):
  - `GET /months/2026-08/analysis` (`completed`, `queued`, `failed`), `GET /months/2026-08`, `GET /supporting_documents`, and `GET /months/2026-08/matches` (with document picker expanded) inspected visually at `1280x900` and `390x844`.
  - All 4 pages reported `scrollWidth === innerWidth` (`ok=true`) at both `1280x900` and `390x844`.
  - Clicked `"Resgatar para documentos"` inside `/supporting_documents` (`<turbo-frame id="sem-mes">`): moved row out of Pix triage (`pix_before=2 -> pix_after=1`) and rendered success toast `"Documento resgatado para a lista principal."`.
  - Confirmed `queued` state renders `data-controller="analysis-poll" data-analysis-poll-interval-ms-value="2000"`.
  - Confirmed `failed` state renders `role="alert"` with `MonthAnalysis::UNAVAILABLE_MESSAGE` while keeping deterministic Bloco 1 and Bloco 3 visible.
  - Confirmed `matches` document picker keeps `pix_proof` docs selectable and labeled `Comprovante Pix`.

## Problems found

### 1. [Medium] `confirm_ready_for` can silently overwrite a concurrently marked exception (Criterion 4)
- **Where:** `app/models/month_analysis.rb:94-105`, `app/models/match.rb:79-97`
- **Evidence:** In `MonthAnalysis.confirm_ready_for`, exception items check `next unless payment&.reload&.missing_document?` (line 107), but **match items do not**. `Match#persist_confirm` only rejects `locked_payments.any? { |payment| payment.match_id.present? }` and then runs `payment.update!(match_id: id, document_exception_kind: nil, extra_exception_kind_id: nil)` (line 95). If a coordinator marks a Bloco 1 payment as an exception between `ReviewBlocks#call` and `Match.confirm`, batch confirm silently wipes the exception instead of skipping the stale item safely.
- **Fix:** Check `next unless item.payments.all? { |p| p.reload.missing_document? }` (or lock & check inside `confirm_ready_for` / `Match#persist_confirm`) before confirming each match item, and add a stale-item test.

### 2. [Medium] Closing a month while `MonthAnalysis` is `queued`/`running` causes infinite 2s polling
- **Where:** `app/models/month_analysis.rb:45`, `app/views/month_analyses/show.html.erb:22`
- **Evidence:** `MonthAnalysis.perform_for` does `return if month.closed?` without updating `status`, leaving the row permanently `queued` (or `running`). `app/views/month_analyses/show.html.erb:22` renders `data-controller="analysis-poll"` whenever `@analysis&.in_progress?` without checking `!@month.closed?`. Opening `/months/:year_month/analysis` on that closed month shows `"Analisando pagamentos e documentos em segundo plano…"` and reloads every 2 seconds forever.
- **Fix:** Guard `<% if !@month.closed? && @analysis&.in_progress? %>` in `show.html.erb`, and consider transitioning `queued -> failed` (or a terminal note) when `perform_for` finds `month.closed?`.

### 3. [Medium] Extra Pix proofs are never triaged when all payments already have deterministic matches/exceptions
- **Where:** `app/models/assisted_suggestion.rb:49-52`, `app/models/month_analysis.rb:48-60`
- **Evidence:** `MonthAnalysis.perform_for` delegates Pix detection exclusively to `AssistedSuggestion.refresh_for(month)`. When `residual_payments.empty?`, `Refresher#call` returns `status: :nothing_pending, pix_proof_document_ids: []` without calling `AssistedSuggestionReader`. In a month where all payments match deterministically (or are marked as exceptions), mixed-in extra Pix proofs in `Sem mês` will not be flagged during `"Analisar mês com IA"`.
- **Note:** Acceptable if documented as a deliberate cost-saving constraint; otherwise call out clearly or handle residual Pix-only triage.

### 4. [Medium — Test Gaps] Several spec rules have no test that would fail if broken
Each rule below was checked by reading the specs against the implementation:
- **Criterion 2 — `VisionDocumentReader` `pix_proof` parsing (`app/models/vision_document_reader.rb:228-235`):** Zero unit tests in `spec/`. Hardcoding `pix_proof: false` would leave all specs green. (Also note: `sanitize_result` at lines 224–226 returns `Miss.new` when the other 5 fields are `nil`, dropping `pix_proof: true` on an unreadable Pix proof.)
- **Criterion 2 — `AssistedSuggestionReader::HttpClient` `confidence` & `pix_proof_document_ids` parsing (`app/models/assisted_suggestion_reader.rb:187,202,221,226-228`):** Zero unit tests in `spec/`. `spec/models/month_analysis_spec.rb` uses `AssistedSuggestionReader::Fake`, so breaking `sanitize_confidence` or `strict_int_array(parsed["pix_proof_document_ids"])` would leave all specs green.
- **Criterion 2 — `flag_pix_proofs` `.unmatched` and month scoping (`app/models/month_analysis.rb:81-84`):** `spec/models/month_analysis_spec.rb:47-81` tests only foreign-org doc protection. Removing `.unmatched` or `.where(month_id: [nil, month.id])` would leave all specs green.
- **Criterion 3 — High-confidence assisted exception in Bloco 1 & weak deterministic matches:** `spec/models/month_analysis_spec.rb:87-140` does not test a `confidence: "high"` assisted exception going to `ready_items`, nor weak deterministic matches (`:greater` / `:lesser`) falling through to `missing_items`.
- **Criterion 4 — `confirm_ready_for` exceptions, closed month, and stale items:** `spec/models/month_analysis_spec.rb:142-162` tests only 1 match in Bloco 1 and 1 attention match in Bloco 2. It does not test confirming a Bloco 1 exception, rejecting a closed month, or skipping a concurrently changed item.
- **Criterion 5 — `confirm_item_for` cross-org / closed-month guards:** `spec/models/month_analysis_spec.rb:164-198` does not test foreign-org `extra_exception_kind_id`, foreign-org `supporting_document_ids`, or closed month at the model layer.
- **Criterion 6 — `perform_for` `rescue StandardError` branch:** `spec/models/month_analysis_spec.rb:200-214` covers `unavailable!` only; raising inside the reader is untested.
- **Criterion 7 / Surface — `PATCH /supporting_documents/:id/triage` HTTP guards:** Zero request tests for unsigned `302 /login`, other-org `404`, non-owner submitter `404`, submitter with `month_id` present `422`, matched document `422`, closed month `422`, or invalid `triage_status` `422`.
- **Criterion 8 — `role="status"` & polling stops after completion:** `spec/requests/month_analyses_spec.rb:70-83` does not assert `role="status"`, does not test `status: "running"`, and does not assert `data-controller="analysis-poll"` is absent when `completed` or `failed`.

### 5. [Low] Minor UX and hardening notes
- **Lost typed `Observação` on `422` (`app/controllers/month_analyses_controller.rb:71-73`, `app/views/month_analyses/_block_attention.html.erb:36`):** When `confirm_item` fails (e.g. `Match::LESSER`), re-rendering `:show` resets the textarea to `item.draft_observation`.
- **Confirm actions active while `analysis.in_progress?` (`app/views/month_analyses/show.html.erb:22-36`):** While polling every 2s, Bloco 1/2/3 forms remain interactive underneath the progress banner, so typing in `Observação` mid-poll is wiped on reload.
- **Currency wrapping at `390x844` (minor visual polish):** On mobile (`390x844`), `R$` wraps onto a separate line from the amount in `_block_ready.html.erb`, `_block_missing.html.erb`, `_pix_triage.html.erb`, and `_sem_mes.html.erb` (e.g., `Pix Padaria Central · R$\n150,00`). Wrapping `format_reais(...)` in `whitespace-nowrap` prevents split currency strings.
- **`safe_return_path` backslash edge case (`app/controllers/supporting_documents_controller.rb:168-173`):** Checking `candidate.start_with?("/") && !candidate.start_with?("//")` does not reject `"/\\evil.example"`.
- **`request.md` note on payee mismatch:** `request.md` mentions *"favorecido no banco diferente do emitente do documento"* in Bloco 2. Per the settled decision in `request.md` and `plan.md`, exact-amount deterministic matches still go to Bloco 1 regardless of payee substring match, while assisted proposals carry `confidence: "attention"` when context is uncertain.

## Request sentence-by-sentence summary

| Requirement | Status |
| --- | --- |
| Manual close flow works without ever triggering AI analysis | ✅ Pass |
| `"Analisar mês com IA"` runs in background (Active Job / Solid Queue) with progress indicator and zero auto-confirms | ✅ Pass (see Bug #2 for closed-while-queued edge case) |
| 3 blocks (**Prontos para confirmar**, **Precisam de atenção**, **Faltando documento**) with short reason and editable `Observação` | ✅ Pass (see minor `422` UX note) |
| Batch/single confirm on Bloco 1, single decision on Bloco 2 | ✅ Pass (see Bug #1 for stale exception overwrite) |
| Pix/transfer proofs separated with rescue/discard and preserved for manual match inclusion | ✅ Pass (see #3 for `residual_payments.empty?` edge case) |
| Provider failure/unavailability does not block manual flow or deterministic engine | ✅ Pass |
