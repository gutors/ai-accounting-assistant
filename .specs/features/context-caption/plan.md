# Context caption on supporting documents

**Approved**: 2027-01-01 - user: "Aprovo"
**Settled mid-build:** none
**Review:** sent at fc4fa86
**Fix pass:** done - promoted batch_caption on 2->1 shrink and cleared stale batch state (#1), expanded open-editor overflow and PATCH boundary specs (#2)

## Problem

When coordinators or submitters send a photo or PDF of a supporting document, they often have a short context phrase explaining the expense (for example, *"Pgto Cesar 3 notas"*, *"Notas leo cartório"*, *"Sinal pagamento César compra regulador voltagem 27/08"*). Today, supporting document upload only has the formal `Observação` field (which also goes to the accountant's summary spreadsheet on unmatched documents), there is no batch-level caption to apply one context phrase across a group of uploaded files, and document rows in the match workspace (`matches/_workspace`) do not display document context during reconciliation. Evidence: `app/views/supporting_documents/_insert_book.html.erb`, `app/views/supporting_documents/_insert_lote.html.erb`, `app/views/matches/_workspace.html.erb`, and issue #201.

When this ships, coordinators and submitters can record an optional short **Legenda de contexto** (`context_caption`) separate from `Observação` on single and batch uploads (including one batch caption applied across grouped files), see it on document lists, document detail/edit, month unmatched pool, and the match workspace, and preserve external-channel captions (such as future WhatsApp #203) read-only in the same field ready for AI analysis (#197/#200).

## Shape

Reuses `SupportingDocument`, `SupportingDocument::InsertBatch`, `SupportingDocument::SefazConfirm`, `SupportingDocumentsController`, `document-lote` Stimulus controller, `month-match` Stimulus controller (which clones `.match-row-content`), and the existing Livro-caixa views (`_insert_book`, `_insert_lote`, `_sem_mes`, `edit`, `months/show`, `matches/_workspace`, `matches/_completed`). All validation, trimming, length checks, channel-lock enforcement, and batch fallback resolution run in Ruby models covered by RSpec model, request, and system specs, never in ERB views.

1. Submitter (single upload) or coordinator (single or batch upload) enters an optional `context_caption` (and in coordinator batch mode with 2+ files, an optional `batch_caption` applied across items without an explicit per-item override) -> `SupportingDocumentsController` (exists) -> `SupportingDocument` (exists) / `SupportingDocument::InsertBatch` (exists)
2. `SupportingDocument` (exists) strips whitespace, enforces `<= 500` chars, persists `context_caption` and `intake_channel` (`"web"` default, or `"whatsapp"` for external intake) (door 1), and never lets `context_caption` overwrite XML/SEFAZ `amount_cents`, `document_on`, or `payee`
3. When editing via `PATCH /supporting_documents/:id`, `SupportingDocument` (exists) allows updating `context_caption` for `"web"` documents (within existing open-month and submitter rules), rejects changes to `context_caption` with `422` when `intake_channel` is external (`context_caption_locked?`), and `SupportingDocument::SefazConfirm` (exists) preserves both `context_caption` and `intake_channel`
4. Readers render `context_caption` cleanly via `SupportingDocumentsViews` (exists: `_sem_mes`, `edit`), `MonthsViews` (exists: `months/show` unmatched pool), and `MatchesViews` (exists: `_workspace` picker/selected docs and `_completed` details), while `SummarySpreadsheet` (exists) stays unchanged (`observation` only)

```mermaid
sequenceDiagram
    participant U as Operator
    participant SDC as SupportingDocumentsController
    participant SD as SupportingDocument
    participant IB as SupportingDocument::InsertBatch
    participant SC as SupportingDocument::SefazConfirm
    participant SDV as SupportingDocumentsViews
    participant MV as MonthsViews
    participant MTV as MatchesViews
    participant SS as SummarySpreadsheet
    U->>SDC: 1. POST create / batch with context_caption or batch_caption
    SDC->>IB: 1. insert_batch (applies batch_caption fallback per item)
    IB->>SD: 2. submit (trim, <=500, persist context_caption & intake_channel)
    SDC->>SD: 2. insert / apply (validate editability & channel lock)
    SDC->>SC: 3. confirm_identified_sefaz (preserves context_caption & intake_channel)
    SD-->>SDV: 4. render context_caption in _sem_mes and edit
    SD-->>MV: 4. render context_caption in months/show unmatched pool
    SD-->>MTV: 4. render context_caption in matches _workspace and _completed
    SD-->>SS: 4. SummarySpreadsheet keeps reading observation only
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | Introduces `context_caption` (short operational context phrase from upload or external channel) and `intake_channel` (`"web"` vs `"whatsapp"`) on `SupportingDocument`, distinct from `observation` (formal note edited by the coordinator and printed in `SummarySpreadsheet` for unmatched documents). `Match#observation` lesser-sum requirement is untouched |
| stored data | Two new columns on `supporting_documents` (door 1): `context_caption` (`text`, nullable) and `intake_channel` (`string`, NOT NULL, default `"web"`); existing rows receive `context_caption = nil` and `intake_channel = "web"` with zero backfill needed |
| readers | `supporting_documents/_insert_book`, `supporting_documents/_insert_lote` (+ `document_lote_controller.js`), `supporting_documents/_sem_mes`, `supporting_documents/edit`, `months/show` (`Documentos sem casamento`), `matches/_workspace` (picker and selected docs), `matches/_completed` (match details). `SummarySpreadsheet` explicitly keeps reading `observation` only |

```mermaid
erDiagram
    Organization ||--o{ SupportingDocument : "owns"
    Account ||--o{ SupportingDocument : "submits"
    Month |o--o{ SupportingDocument : "holds"
    Match |o--o{ SupportingDocument : "covers"
```

New: `context_caption` (`text`, nullable) and `intake_channel` (`string`, NOT NULL, default `"web"`) columns on `SupportingDocument` (door 1). One-way constraints: `intake_channel` NOT NULL default `"web"` and external-channel immutability contract for `context_caption` consumed by future #197/#200/#203.

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `POST /supporting_documents` | existing fields + optional `context_caption` | redirect to `/supporting_documents` with toast or `422` echo preserving `context_caption` | `302`, `422`, `302` `/login`, `404` | coordinator or submitter on focused org; unsigned `302` `/login` |
| `POST /supporting_documents/batch` | existing `documents[]` items (each accepting optional `context_caption`) + optional top-level `batch_caption` | Turbo Stream / redirect with toast or `422` error | `200`, `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter `404` |
| `PATCH /supporting_documents/:id` | existing fields + optional `context_caption` | redirect to `/supporting_documents` with toast or `422` on `edit` | `302`, `422`, `302` `/login`, `404` | focused coordinator or owning submitter (when `month_id` is nil); unsigned `302` `/login`; other org or non-owner submitter `404` |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| Separate `context_caption` and `intake_channel` columns on `supporting_documents` | `t.text :context_caption` (nullable, stripped, max `500` chars) and `t.string :intake_channel, null: false, default: "web"` (`%w[web whatsapp]`). `context_caption_locked?` returns `intake_channel != "web"`. `SupportingDocument.insert` accepts `context_caption:` and `intake_channel:` so future WhatsApp (#203) writes into the same column locked against edits, while AI (#197/#200) reads `document.context_caption` directly | Reusing `observation` (mixes informal chat captions with formal notes exported to the accountant's `SummarySpreadsheet` and prevents locking external origin captions separately); boolean `context_caption_locked` without channel name (loses origin channel needed by #203 UI label) |

- Nothing else in this change is hard to reverse

## Criteria

### S1: Persist and edit `context_caption` with `intake_channel` lock on single uploads (P1)

Submitters and coordinators can attach an optional short `Legenda de contexto` on single document uploads and edit it when submitted via web, while external-channel captions stay read-only and XML/SEFAZ fiscal fields are never overwritten.

**Acceptance Criteria**

1. WHEN a coordinator or submitter POSTs `/supporting_documents` with a valid document and `context_caption: "  Pgto Cesar 3 notas  "` THEN the system SHALL persist `context_caption: "Pgto Cesar 3 notas"`, `intake_channel: "web"`, and SHALL keep `observation` separate (nil unless submitted)
   - `context_caption` blank or whitespace-only → persisted as `nil`; `context_caption` 500 chars → accepted; 501 chars → `422` `Legenda de contexto pode ter no máximo 500 caracteres`
2. WHEN an authorized NF-e XML is uploaded with `context_caption: "Notas leo cartório"` THEN `SupportingDocument` SHALL persist `context_caption: "Notas leo cartório"` AND SHALL keep `amount_cents`, `document_on`, and `payee` from the authorized XML (`fields_origin: "uploaded_xml"`, locked)
3. WHEN a single-upload `POST /supporting_documents` fails with `422` (for example missing required fields) THEN the re-rendered form (`_insert_book`) SHALL preserve the typed `context_caption` value alongside the other echoed inputs
4. WHEN an operator PATCHes `/supporting_documents/:id` on a `"web"` document (open/no month for coordinator, no month for owning submitter) with a new `context_caption` THEN the system SHALL persist the updated `context_caption` without changing `observation` or locked XML/SEFAZ fields; IF the document belongs to a closed month THEN the system SHALL respond `422` (`Mês fechado`) and keep the previous `context_caption`
5. WHILE a `SupportingDocument` has `intake_channel: "whatsapp"` and `context_caption: "Sinal pagamento César 27/08"`, WHEN a coordinator opens `GET /supporting_documents/:id/edit` THEN the `context_caption` field SHALL be disabled/read-only with origin label `Legenda original (WhatsApp)` while `Observação` stays editable; IF a client PATCHes `/supporting_documents/:id` attempting to change `context_caption` THEN the system SHALL respond `422` (`A legenda original enviada por outro canal não pode ser alterada`) and SHALL preserve `"Sinal pagamento César 27/08"`; WHEN the coordinator PATCHes only `observation` on that document THEN the system SHALL succeed (`302`) and preserve `context_caption`
6. WHEN `confirm_identified_sefaz` updates a document's fiscal fields from SEFAZ THEN `context_caption` and `intake_channel` SHALL remain preserved intact
7. WHEN `SummarySpreadsheet` builds for a month with an unmatched document that has `context_caption: "Pgto Cesar 3 notas"` and `observation: "pago em dinheiro"` THEN `Documentos sem casamento` SHALL output `"pago em dinheiro"` in `Observação` and SHALL not overwrite it with `context_caption`

### S2: Batch caption and per-item caption in coordinator batch upload (P1)

A coordinator uploading a batch of files can type one optional `Legenda do lote` applied to all files in the batch and optionally override the `Legenda de contexto` on an individual file.

**Acceptance Criteria**

8. WHEN a coordinator POSTs `/supporting_documents/batch` with `batch_caption: "Pgto Cesar 3 notas"` and 2 documents (first without `context_caption`, second with `context_caption: "Cupom combustível"`) THEN the first persisted `SupportingDocument` SHALL have `context_caption: "Pgto Cesar 3 notas"` and the second SHALL have `context_caption: "Cupom combustível"`, both with `intake_channel: "web"`
   - `batch_caption` over 500 chars → `422` and 0 documents persisted; submitter POST `/supporting_documents/batch` → `404`
9. WHEN a coordinator opens `/supporting_documents` and queues 2+ files in `_insert_lote` THEN the batch editor SHALL show both `Legenda do lote (opcional)` (applying to items without a custom override) and `Legenda de contexto (opcional)` for the selected item; submitting `Incluir prontos` SHALL persist the effective `context_caption` on every inserted document
10. WHEN a coordinator queues 1 file in `_insert_lote` THEN `Legenda de contexto (opcional)` SHALL be editable in the book panel and persisted on `Incluir documento`

### S3: Display `context_caption` in document lists, month pool, and match workspace (P1)

Coordinators and submitters see `context_caption` wherever they review documents and reconcile matches, with clean Livro-caixa wrapping on desktop and mobile.

**Acceptance Criteria**

11. WHEN an operator views `GET /supporting_documents` (`Sem mês`) with a document that has `context_caption: "Pgto Cesar 3 notas"` THEN that document row SHALL display `Legenda: Pgto Cesar 3 notas` cleanly separated from `observation`
12. WHEN a coordinator views `GET /months/2026-05` (`Documentos sem casamento` after accounts are confirmed) THEN a pool document row with `context_caption` SHALL display `Legenda: Pgto Cesar 3 notas`
13. WHEN a coordinator opens `GET /months/2026-05/matches` THEN every unmatched document with `context_caption` SHALL display `Legenda: Pgto Cesar 3 notas` both in the document picker list and in `Documentos selecionados` when selected (including suggested matches), AND confirmed matches in `Casamentos confirmados` (`Ver detalhes`) SHALL include `Legenda: Pgto Cesar 3 notas` on that document line; the lesser-sum `Observação do casamento` requirement SHALL remain unchanged
14. WHEN `/supporting_documents` (coordinator batch + submitter single), `/supporting_documents/:id/edit`, `/months/2026-05`, and `/months/2026-05/matches` are rendered at desktop (`1280x900`) and mobile (`390x844`) with a long `context_caption` THEN all layouts SHALL have zero horizontal overflow (`scrollWidth <= innerWidth`)

## Out of scope

| Excluded | Why |
| --- | --- |
| Changing `Match#observation` mandatory rule when documents sum to less than payment(s) | Explicitly excluded by issue #201 |
| Enabling batch upload for Submitters | User chose to keep existing per-role flows (single upload for submitter, batch + single for coordinator) |
| Building AI analysis (#197/#200) or WhatsApp webhook ingestion (#203) | Separate v2 issues; #201 provides the persisted `context_caption` + `intake_channel` contract they consume |
| Exporting `context_caption` into `SummarySpreadsheet` | `observation` remains the formal note for the accountant |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Maximum length for `context_caption` | `500` characters (`CONTEXT_CAPTION_MAX = 500`) | Generous for short context phrases and WhatsApp captions while preventing multi-kilobyte dumps in list rows | y |
| Allowed `intake_channel` values | `"web"` (default) and `"whatsapp"`; any channel other than `"web"` locks `context_caption` read-only | Clean contract directly ready for #203 without needing a schema change later | y |
| Batch caption override precedence | Per-item `context_caption` overrides `batch_caption`; blank per-item falls back to `batch_caption` | Lets the coordinator type one caption for a 3-note reimbursement and tweak just one note if needed | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- GitHub issue #201 ("Legenda de contexto no envio de documentos de suporte") - binding - scope, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
