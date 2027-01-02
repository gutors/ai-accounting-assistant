# Monthly AI analysis: Pix proof triage and 3-block review

**Approved**: 2027-01-02 - user: "Aprovo"
**Settled mid-build:** none
**Review:** sent at 60f368d
**Fix pass:** done - prevented confirm_ready_for overwriting concurrent exceptions, stopped polling on closed months (and transitioned queued analysis to failed), allowed Pix triage when only residual docs remain, preserved pix_proof-only VisionDocumentReader results, blocked backslash return_to redirects, added whitespace-nowrap on amounts, and added regression/guard specs

## Problem

Even with individual document vision reading (`#195`) and residual match/exception suggestions (`#197`), coordinators still have to separate non-fiscal bank/Pix transfer proofs mixed into uploaded batches manually and inspect every pending payment one by one inside the linear `Casar pagamentos` workspace. In real NGO closes, nearly half of submitted images are Pix proofs while only a few specific ones explain value divergences (such as an advance paid separately) and need an `Observação`. Coordinators pay that triage and review time on every monthly close. Evidence: `app/views/months/show.html.erb`, `app/views/matches/_workspace.html.erb`, `app/models/assisted_suggestion.rb`, and GitHub issue #200.

When this ships, coordinators can optionally trigger **"Analisar mês com IA"** on an open month to run background analysis via Active Job / Solid Queue, separate likely Pix proofs into a dedicated triage section (with `"Resgatar para documentos"`, `"Descartar"`, and manual match inclusion preserved), and review pending items grouped into **Prontos para confirmar** (batch or single confirm), **Precisam de atenção** (single decision with editable `Observação`), and **Faltando documento**, while keeping the manual close flow 100% functional even if the AI provider is unconfigured or fails.

## Shape

Reuses `Month`, `Payment`, `SupportingDocument`, `Match`, `Suggestion`, `ExceptionSuggestion`, `AssistedSuggestion`, `AssistedSuggestionReader`, `VisionDocumentReader`, `ApplicationJob` (Solid Queue), `SupportingDocumentsController`, `months/show.html.erb`, and `matches/_workspace.html.erb` instead of duplicating reconciliation, matching, or document deletion flows. All background state transitions, 3-block classification, Pix proof triage updates, batch/single confirmation guards, and provider fault degradation run in Ruby models and jobs covered by RSpec model, job, and request specs, never in ERB views.

1. Coordinator clicks `"Analisar mês com IA"` (`POST /months/:year_month/analysis`) on `months/show.html.erb` (exists) -> `MonthAnalysesController` (new) -> `MonthAnalysis` (door 1) enqueues `MonthAnalysisJob` (door 2) and redirects `302` to `GET /months/:year_month/analysis`
2. `MonthAnalysisJob` (door 2) transitions `MonthAnalysis` (door 1) `queued -> running`, invokes `AssistedSuggestion` (exists) -> `AssistedSuggestionReader` (exists), updates `confidence` (`"high"` | `"attention"`) on persisted `AssistedSuggestion` rows and flags unmatched `pix_proof_document_ids` on `SupportingDocument` (exists) as `triage_status: "pix_proof"`, then marks `MonthAnalysis` `completed` (or `failed` when unavailable) without confirming any `Match` or marking any `Payment`
3. While `MonthAnalysis` (door 1) is `queued` or `running`, `GET /months/:year_month/analysis` renders clear progress status and polls every 2 seconds via `analysis-poll` (new) until `completed` or `failed`
4. When loaded, `MonthAnalysis` (door 1) classifies current month state into 3 blocks (**Prontos para confirmar**, **Precisam de atenção**, **Faltando documento**) plus the separated **Comprovantes de transferência/Pix (triagem)** section
5. Coordinator confirms Bloco 1 in batch (`POST /months/:year_month/analysis/confirm_ready`) or confirms individual items from Bloco 1 / Bloco 2 (`POST /months/:year_month/analysis/confirm_item` with editable `observation`), or rescues/discards Pix proofs via `PATCH /supporting_documents/:id/triage` / `DELETE /supporting_documents/:id` (`SupportingDocumentsController`, exists) -> `Match` (exists) / `Payment` (exists) / `SupportingDocument` (exists)

```mermaid
sequenceDiagram
    participant U as Coordinator
    participant MS as months/show.html.erb
    participant MAC as MonthAnalysesController
    participant MA as MonthAnalysis
    participant JOB as MonthAnalysisJob
    participant AS as AssistedSuggestion
    participant ASR as AssistedSuggestionReader
    participant SD as SupportingDocument
    participant AP as analysis-poll
    participant SDC as SupportingDocumentsController
    participant MP as Match / Payment
    U->>MS: 1. click Analisar mês com IA
    MS->>MAC: 1. POST /months/:year_month/analysis
    MAC->>MA: 1. enqueue_for(month)
    MA->>JOB: 1. perform_later(analysis.id)
    MAC-->>U: 1. 302 GET /months/:year_month/analysis
    JOB->>MA: 2. queued -> running
    JOB->>AS: 2. refresh_for(month)
    AS->>ASR: 2. suggest(payload)
    ASR-->>AS: 2. matches (+confidence), exceptions, pix_proof_document_ids
    JOB->>SD: 2. mark unmatched pix_proof_document_ids
    JOB->>MA: 2. completed or failed (0 auto-confirms)
    U->>AP: 3. poll every 2s while queued/running
    AP->>MAC: 3. GET /months/:year_month/analysis
    MAC->>MA: 4. classify 3 blocks + Pix triage
    MAC-->>U: 4. render 3 blocks + triage section
    U->>MAC: 5. confirm_ready / confirm_item
    MAC->>MP: 5. confirm Match or Payment exception
    U->>SDC: 5. PATCH triage / DELETE Pix proof
    SDC->>SD: 5. rescue to document or discard
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | `AssistedSuggestion` adds `confidence` (`"high"` \| `"attention"`); `SupportingDocument` adds `triage_status` (`"document"` \| `"pix_proof"`); `VisionDocumentReader::Result` and `AssistedSuggestionReader::Result` optionally report Pix proof flags (`pix_proof` / `pix_proof_document_ids`). Manual close flow (`months/show`, `matches/show`) remains 100% operational without ever running analysis |
| stored data | New `month_analyses` table, `assisted_suggestions.confidence` (NOT NULL default `"attention"`), and `supporting_documents.triage_status` (NOT NULL default `"document"`) (door 1); existing rows receive safe defaults with zero backfill needed |
| readers | `months/show.html.erb` (entry button), `month_analyses/show.html.erb` (new 3-block review + Pix triage), `supporting_documents/_sem_mes.html.erb` (separates `pix_proof` documents), `matches/_workspace.html.erb` (keeps `pix_proof` documents selectable manually with subtle label) |

```mermaid
erDiagram
    Organization ||--o{ Month : "owns"
    Month ||--o| MonthAnalysis : "tracks"
    Month ||--o{ AssistedSuggestion : "stores"
    Month ||--o{ Payment : "contains"
    Month ||--o{ Match : "confirms"
    Organization ||--o{ SupportingDocument : "owns"
```

New: `MonthAnalysis` belonging to `Month` (unique `month_id`), `assisted_suggestions.confidence` (NOT NULL default `"attention"`), and `supporting_documents.triage_status` (NOT NULL default `"document"`) (door 1).

```mermaid
stateDiagram-v2
    [*] --> queued : enqueue_for(month)
    queued --> running : MonthAnalysisJob starts
    running --> completed : analysis finished
    running --> failed : provider unavailable or error
    completed --> queued : re-run requested
    failed --> queued : retry requested
```

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `GET /months/:year_month/analysis` | — | 3-block review + Pix triage or progress view | `200`, `302` `/login`, `404` | focused coordinator on month with visible movements; unsigned `302` `/login`; submitter or other org `404` |
| `POST /months/:year_month/analysis` | — | enqueues `MonthAnalysisJob`, redirects `302` to `/months/:year_month/analysis` | `302`, `422` (`Mês fechado`), `302` `/login`, `404` | focused coordinator on open month with visible movements; unsigned `302` `/login`; submitter or other org `404` |
| `POST /months/:year_month/analysis/confirm_ready` | — | confirms all Bloco 1 items atomically, redirects `302` to `/months/:year_month/analysis` with toast | `302`, `422` (`Mês fechado`), `302` `/login`, `404` | focused coordinator on open month with visible movements; unsigned `302` `/login`; submitter or other org `404` |
| `POST /months/:year_month/analysis/confirm_item` | `item_kind` (`match`\|`exception`), `payment_ids[]`, `supporting_document_ids[]`, `observation`, `exception_kind`, `extra_exception_kind_id` | confirms one match or exception, redirects `302` to `/months/:year_month/analysis` with toast | `302`, `422`, `302` `/login`, `404` | focused coordinator on open month with visible movements; unsigned `302` `/login`; submitter or other org `404` |
| `PATCH /supporting_documents/:id/triage` | `triage_status` (`document`\|`pix_proof`), optional `return_to` | updates `triage_status` on unmatched doc, redirects `302` with toast | `302`, `422`, `302` `/login`, `404` | focused coordinator (or owning submitter when `month_id` nil); unsigned `302` `/login`; other org or non-owner submitter `404` |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| `month_analyses` table + `assisted_suggestions.confidence` + `supporting_documents.triage_status` | `month_analyses`: `month_id` (bigint FK NOT NULL unique index), `status` (string NOT NULL default `"queued"` in `queued`/`running`/`completed`/`failed`), `error_message` (string nullable), `started_at` (datetime nullable), `finished_at` (datetime nullable), `pix_flagged_count` (integer NOT NULL default `0`), timestamps. `assisted_suggestions.confidence` (string NOT NULL default `"attention"` in `high`/`attention`). `supporting_documents.triage_status` (string NOT NULL default `"document"` in `document`/`pix_proof`) | Ephemeral session/cache state (lost across Solid Queue worker process boundaries or page reloads) or deleting Pix proofs automatically (violates rescue/manual-use requirement) |
| `MonthAnalysisJob` (Active Job / Solid Queue) + 2s Stimulus polling | `app/jobs/month_analysis_job.rb` inheriting `ApplicationJob` (Solid Queue default), paired with `app/javascript/controllers/analysis_poll_controller.js` polling every `2000ms` while `queued`/`running` | Running AI analysis synchronously inside the HTTP request (blocks Puma thread and risks timeouts) or adding Action Cable WebSockets for a short 5–15s transition |

- Nothing else in this change is hard to reverse

## Criteria

### S1: Schema, `MonthAnalysisJob`, Pix triage persistence, and `ReviewBlocks` 3-block classification + confirmation rules (P1)

Background analysis transitions cleanly through Active Job / Solid Queue, tags Pix proofs safely without mutating matched or foreign documents, classifies current month state into 3 exact blocks, and supports batch confirmation of Bloco 1 only plus single confirmation with observation validation.

**Acceptance Criteria**

1. WHEN `MonthAnalysis.enqueue_for(month)` is called on an open month THEN it SHALL persist `status: "queued"` on `month.month_analysis` and enqueue `MonthAnalysisJob`; running `MonthAnalysisJob` SHALL transition `queued -> running -> completed` (or `failed` when unavailable), record `started_at`/`finished_at`, and create `0` `Match` rows and mark `0` `Payment` exceptions; closed month SHALL return `Month::CLOSED` without enqueuing
2. WHEN `AssistedSuggestionReader` returns proposals with `confidence` (`"high"` | `"attention"`, defaulting to `"attention"`) and `pix_proof_document_ids` (strict positive int array) THEN `MonthAnalysisJob` SHALL persist `confidence` on `AssistedSuggestion` rows and mark matching unmatched residual org documents as `triage_status: "pix_proof"` (never mutating matched or foreign-org documents); `VisionDocumentReader` SHALL optionally parse `pix_proof` (boolean, default `false`) without breaking `#195`
3. WHEN `MonthAnalysis::ReviewBlocks` classifies an open month THEN it SHALL partition pending items into three disjoint blocks:
   - **Bloco 1 (`ready_items`)** SHALL contain strong deterministic matches (without `pix_proof` docs), strong deterministic `accountant_fee` exceptions, high-confidence assisted matches with `sum(docs) >= sum(payments)` and no `pix_proof` docs, and high-confidence assisted exceptions
   - **Bloco 2 (`attention_items`)** SHALL contain assisted matches with `confidence: "attention"`, any match with `sum(docs) < sum(payments)` (carrying editable `draft_observation`), any match involving a `pix_proof` doc, and assisted exceptions with `confidence: "attention"`
   - **Bloco 3 (`missing_items`)** SHALL contain remaining missing payments of `month` not covered by Bloco 1 or Bloco 2
4. WHEN `MonthAnalysis.confirm_ready_for(month)` runs THEN it SHALL confirm all current Bloco 1 matches and exceptions atomically and SHALL NEVER confirm any Bloco 2 item; stale items changed concurrently SHALL be skipped safely
5. WHEN `MonthAnalysis.confirm_item_for(month, ...)` runs THEN it SHALL confirm one match (rejecting blank observation when `sum(docs) < sum(payments)` with `Match::LESSER`, accepting edited observation) or one exception (rejecting inactive/foreign offers with `Payment::UNKNOWN_KIND`)
6. IF `AssistedSuggestionReader` is unconfigured or returns `Unavailable` THEN `MonthAnalysis` SHALL transition to `failed` with a clear non-blocking message AND `ReviewBlocks` SHALL still surface deterministic Bloco 1 items and Bloco 3 missing payments while manual `/months/:ym` and `/months/:ym/matches` continue working unchanged

### S2: `MonthAnalysesController`, `/months/:year_month/analysis` 3-block UI, polling progress, Pix triage actions, and entry button (P1)

Coordinators launch analysis optionally from `/months/:year_month`, follow background progress automatically, confirm Bloco 1 in batch or Bloco 2 one by one with editable observations, and rescue or discard Pix proofs while keeping manual selection available.

**Acceptance Criteria**

7. WHEN a coordinator opens `GET /months/:year_month` on an open month with visible movements THEN the page SHALL display `"Analisar mês com IA"` (or `"Ver análise do mês"` when an analysis exists) while keeping `Casar pagamentos` and `Fechar para envio` fully usable without ever running analysis; submitter or other org SHALL get `404` and unsigned SHALL redirect `302` `/login` on all `/months/:ym/analysis*` routes
8. WHEN a coordinator POSTs `/months/:year_month/analysis` THEN the system SHALL enqueue `MonthAnalysisJob` and redirect `302` to `GET /months/:year_month/analysis`; WHILE `status` is `queued` or `running`, the page SHALL show a progress message (`role="status"`) with `data-controller="analysis-poll"` reloading every `2000ms` until `completed` or `failed`
9. WHEN `GET /months/:year_month/analysis` renders `completed` (or deterministic fallback after `failed`) THEN it SHALL display the 3 headings **Prontos para confirmar**, **Precisam de atenção**, and **Faltando documento** with short reasons and editable `Observação` fields on lesser-sum items; clicking `"Confirmar todos os prontos"` SHALL confirm Bloco 1 in batch; clicking individual confirm buttons in Bloco 2 SHALL confirm that item with the edited `Observação`
10. WHEN unmatched `pix_proof` documents exist THEN `GET /months/:year_month/analysis` SHALL display them in a separated **Comprovantes de transferência/Pix (triagem)** section with `"Resgatar para documentos"` (`PATCH /supporting_documents/:id/triage` setting `triage_status: "document"`) and `"Descartar"` (`DELETE /supporting_documents/:id`); those documents SHALL remain selectable manually in `GET /months/:year_month/matches` (labeled `Comprovante Pix`)
11. IF a client POSTs `/months/:year_month/analysis`, `/confirm_ready`, or `/confirm_item` on a closed month THEN the system SHALL respond `422` (`Mês fechado`) without enqueuing jobs or mutating data

### S3: Pix proof separation on `/supporting_documents` (`Sem mês`) and desktop/mobile browser verification (P1)

Pix proofs stay separated on `Sem mês` too, and all updated screens stay clean on desktop and mobile.

**Acceptance Criteria**

12. WHEN an operator views `GET /supporting_documents` (`Sem mês`) containing `pix_proof` documents THEN those documents SHALL appear in a separated triage subsection with `"Resgatar para documentos"` and `"Excluir"` actions while non-Pix fiscal/receipt documents remain in the main `Sem mês` list
13. WHEN `GET /months/:year_month/analysis` (with all 3 blocks, editable `Observação`, and Pix triage section), `GET /months/:year_month`, and `GET /supporting_documents` are rendered at desktop (`1280x900`) and mobile (`390x844`) THEN all layouts SHALL have zero horizontal overflow (`scrollWidth <= innerWidth`)

## Out of scope

| Excluded | Why |
| --- | --- |
| Automatic match confirmation, automatic exception marking, or automatic month close | Explicitly excluded by issue #200 |
| Automatic deletion of Pix proofs without coordinator confirmation | Coordinators must be able to rescue or manually use Pix proofs |
| Historical memory across prior closed months (`#202`) or WhatsApp ingestion (`#203`) | Separate v2 issues outside Bloco 2 |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Review screen placement | Dedicated route `GET /months/:year_month/analysis` linked from `/months/:year_month` | Keeps manual `/months/:ym` and `/months/:ym/matches` clean and unchanged | y |
| Pix proof triage persistence | Persisted `triage_status` (`"document"` \| `"pix_proof"`) on `SupportingDocument` | Allows separated triage in both analysis and `Sem mês` with rescue/discard and manual match use | y |
| 3-block classification rule | Prontos = strong deterministic + high-confidence assisted without divergence/Pix; Atenção = attention confidence, lesser-sum divergence, or Pix; Faltando = remaining | Keeps batch confirmation strictly safe for clean matches while surfacing edge cases for 1-by-1 review | y |
| Background job progress UI | Persisted `MonthAnalysis` status + `2000ms` Stimulus polling | Works reliably with Solid Queue without adding WebSocket complexity | y |
| Polling interval | `2000ms` (`2` seconds) | Responsive progress update without overloading Puma or Postgres | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- GitHub issue #200 ("Análise do mês com IA: triagem de comprovantes de Pix e revisão em 3 blocos") - binding - scope, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
