# AI vision reading for supporting document photos and PDFs

**Approved**: 2027-01-02 - user: "Aprovo"
**Settled mid-build:** none
**Review:** sent at 0252199
**Fix pass:** done - fixed stale recibo preview copy, malformed chaveWrap class attribute, preview_only vision guard, HttpClient envelope/error guards, partial blank-field origin stamps, 0,00 submit gating, PDF max_pages (-f 1 -l 2), disabled kind during identifying/error, and added missing rule specs

## Problem

Today, field extraction from supporting document photos and PDFs relies on local OCR (`tesseract`) and fixed text regexes (`PhotoFields`, `ReciboFields`). JPEG, PNG, and WebP receipts are not read at all, app receipts are discarded, scanned image-only PDFs without a text layer fail to yield fields, and handwritten receipts, faded thermal coupons, or poorly lit photos fall back to full manual typing. Coordinators and submitters pay that manual data-entry cost on every intake — especially in batches of up to 30 files. In addition, `Tipo` (`Nota fiscal` / `Recibo`) is locked read-only during preview even when the document has no fiscal lock from XML or SEFAZ. Evidence: `app/models/supporting_document.rb`, `app/models/supporting_document/recibo_pdf.rb`, `app/models/photo_fields.rb`, `app/models/recibo_fields.rb`, `app/views/supporting_documents/_insert_book.html.erb`, `app/views/supporting_documents/_insert_lote.html.erb`, and GitHub issue #195.

When this ships, photos (JPEG, PNG, WebP) and PDFs that deterministic XML, SEFAZ, public NFC-e QR, and local OCR/PDF extraction could not fully read fall back to a provider-agnostic AI vision reader that suggests `kind`, `amount`, `date`, `payee` (always **quem recebeu** on receipts), and `chave` (when legible) — including partial results and SEFAZ escalation on a 44-digit `chave` — stamped as `"Lido da foto"` with an editable `Tipo` selector whenever fields are not fiscal-locked, while degrading cleanly to manual typing when unconfigured or failing.

## Shape

Reuses `SupportingDocument`, `SupportingDocument::ReciboPdf`, `SupportingDocument::BatchIdentify`, `SupportingDocument::InsertBatch`, `AuthorizedNfe`, `PhotoSymbols`, `SefazConsulta`, `PublicNfceConsulta`, `PhotoFields`, `ReciboFields`, `PhotoPdf`, `SupportingDocumentsController`, `_insert_book`, `_insert_lote`, `document-identify`, and `document-lote` instead of duplicating upload, persistence, or preview flows. All fallback precedence, partial-result merging, SEFAZ escalation, provider dispatch/sanitization/error handling, and `fields_origin` rules run in Ruby models covered by RSpec model and request specs, never in ERB views.

1. Operator uploads photo (JPEG/PNG/WebP) or PDF to `POST /supporting_documents/identify`, `POST /supporting_documents/identify_batch`, or `POST /supporting_documents` -> `SupportingDocumentsController` (exists) -> `SupportingDocument` (exists) / `SupportingDocument::BatchIdentify` (exists)
2. `SupportingDocument` (exists) runs the deterministic pipeline first: `AuthorizedNfe` (exists) for XML; otherwise `PhotoSymbols` (exists) -> `SefazConsulta` (exists) -> `PublicNfceConsulta` (exists) -> `PhotoFields` (exists) -> `ReciboFields` (exists) for PDF receipts. When XML or identified SEFAZ succeeds, fields lock (`ORIGIN_UPLOADED_XML` / `ORIGIN_IDENTIFIED`) and vision is never called.
3. When deterministic extraction does not deliver a complete triple (and `preview_only` and `!skip_photo_extract`), `SupportingDocument` (exists) calls `VisionDocumentReader` (door 1), which converts PDFs via `PhotoPdf` (exists, capped at 2 pages with `-f 1 -l 2`) and calls an OpenAI-compatible HTTP endpoint via Ruby `Net::HTTP` (returning `Miss` when unconfigured, timed out, or errored).
4. If `VisionDocumentReader` (door 1) returns a valid 44-digit `chave` and SEFAZ has not yet been consulted for it, `SupportingDocument` (exists) invokes `SefazConsulta` (exists); if SEFAZ returns XML/Resumo, fiscal fields win and lock (`ORIGIN_IDENTIFIED`). Otherwise, `SupportingDocument` merges full or partial vision fields (`kind`, `amount_cents`, `document_on`, `payee`, `chave`), stamps `fields_origin: ORIGIN_PHOTO` (`"Lido da foto"`) when any of amount/date/payee came from vision, and never overwrites operator-edited params on save.
5. Out: `SupportingDocumentsController` (exists) returns preview Turbo Stream (`_insert_book`) or batch JSON (`identify_batch`) with `"Lido da foto"` origin stamp and an unlocked `Tipo` selector (`Nota fiscal` / `Recibo`, toggling `Chave de acesso`) whenever `!fields_locked?`.

```mermaid
sequenceDiagram
    participant C as SupportingDocumentsController
    participant BI as SupportingDocument::BatchIdentify
    participant SD as SupportingDocument
    participant DET as DeterministicPipeline
    participant VR as VisionDocumentReader
    participant PDF as PhotoPdf
    participant SZ as SefazConsulta
    C->>BI: 1. identify_batch (for batch uploads)
    BI->>SD: 1. identify (per file)
    C->>SD: 1. identify / insert (single photo or PDF)
    SD->>DET: 2. AuthorizedNfe / PhotoSymbols / SefazConsulta / PublicNfceConsulta / PhotoFields / ReciboFields
    DET-->>SD: 2. locked XML/SEFAZ or complete triple (skip vision) or incomplete
    SD->>VR: 3. read(bytes, filename) when incomplete and !skip_photo_extract
    VR->>PDF: 3. png_pages (PDF only, max 2 pages)
    VR-->>SD: 3. Result (full or partial) or Miss
    SD->>SZ: 4. lookup(chave) if valid 44-digit chave not yet consulted
    SZ-->>SD: 4. XML/Resumo (locks ORIGIN_IDENTIFIED) or miss (keep vision editable)
    SD-->>C: 5. preview (_insert_book / identify_batch JSON) with origin stamp & unlocked Tipo
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | `SupportingDocument` photo/PDF extraction now supports JPEG/PNG/WebP and PDF for both `nota_fiscal` and `recibo` via AI vision fallback (including partial results and `chave` SEFAZ escalation), and `Tipo` is editable during preview review whenever `!fields_locked?`. `ORIGIN_PHOTO` (`"Lido da foto"`) covers both local OCR/PDF reads and vision reads; `ORIGIN_UPLOADED_XML` and `ORIGIN_IDENTIFIED` remain immutable |
| stored data | nothing to migrate — reuses existing `supporting_documents` columns (`kind`, `amount_cents`, `document_on`, `payee`, `chave`, `fields_origin`) |
| readers | `supporting_documents/_insert_book` (+ `document_identify_controller.js`), `supporting_documents/_insert_lote` (+ `document_lote_controller.js`), `SupportingDocument::BatchIdentify` |

```mermaid
erDiagram
    Organization ||--o{ SupportingDocument : "owns"
    Account ||--o{ SupportingDocument : "submits"
```

New: nothing - reuses existing `SupportingDocument` columns.

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `POST /supporting_documents/identify` | `file` (or `photo` / `xml`) | Turbo Stream replacing `#identify-preview` and `#identify-book` (now reflects vision fallback, partial fields, `"Lido da foto"` stamp, and unlocked `Tipo` when `!fields_locked?`) or `422` error | `200`, `422`, `302` `/login`, `404` | coordinator or submitter on focused org; unsigned `302` `/login`; no focused org `302` |
| `POST /supporting_documents/identify_batch` | `files[]` (1..30) | JSON `{ items: [{ filename, ok, error, arquivo, kind, amount, date, payee, chave, origin, locked }] }` (reflects vision fallback, partial fields, `"Lido da foto"` stamp, and per-file fault isolation) | `200`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter `404` |
| `POST /supporting_documents` | `file` / `photo` / `xml`, `kind`, `amount`, `date`, `payee`, `chave`, `observation`, `context_caption` | redirect to `/supporting_documents` with toast or `422` echo (accepts operator-switched `kind` on unlocked documents; never overwrites operator edits with vision) | `302`, `422`, `302` `/login`, `404` | coordinator or submitter on focused org; unsigned `302` `/login` |
| `POST /supporting_documents/batch` | `documents[]` (`file`, `kind`, `amount`, `date`, `payee`, `chave`, `observation`, `context_caption`), optional `batch_caption` | Turbo Stream / redirect with toast or `422` error (persists reviewed `kind`, `amount`, `date`, `payee`, and `chave` when `nota_fiscal`) | `200`, `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter `404` |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| Provider-agnostic `VisionDocumentReader` port + OpenAI-compatible HTTP adapter | `VisionDocumentReader` module with `Result = Data.define(:kind, :amount_cents, :document_on, :payee, :chave)` and `Miss = Data.define`, `.current` / `.current=` / `.reset!` (`Fake` in tests, matching `PhotoFields` / `ReciboFields` / `SefazConsulta`). Activated only when `ENV["AI_VISION_API_KEY"]` is present; configured via `AI_VISION_BASE_URL` (default `https://api.openai.com/v1`), `AI_VISION_MODEL` (default `gpt-4o-mini`), and `AI_VISION_TIMEOUT_SECONDS` (default `15`, clamped `1..60`). Uses Ruby stdlib `Net::HTTP` + `JSON` + `Base64` with `response_format: { type: "json_object" }` and strict sanitization (`amount_cents` positive `Integer`, ISO `Date`, `kind` in `%w[nota_fiscal recibo]`, 44-digit `chave`, `payee` <= 200 chars). PDFs render up to the first 2 pages via `PhotoPdf.png_pages`. Any network error, timeout, non-2xx status, or malformed JSON returns `Miss` and logs safely without secrets or document bytes | Coupling to a single vendor SDK gem (`ruby-openai`, `gemini-ai`) before the user finalizes the provider, or blocking document intake when no API key is configured |

- Nothing else in this change is hard to reverse

## Criteria

### S1: Vision fallback pipeline and provider-agnostic `VisionDocumentReader` (P1)

Deterministic extraction always runs first and fiscal sources stay locked; when local extraction does not produce a complete triple, `VisionDocumentReader` reads images and PDFs with strict sanitization, partial merging, SEFAZ escalation, and graceful manual fallback.

**Acceptance Criteria**

1. WHEN an uploaded document contains an authorized XML or returns XML/Resumo from identified `SefazConsulta` THEN `SupportingDocument` SHALL keep the fiscal fields locked (`ORIGIN_UPLOADED_XML` or `ORIGIN_IDENTIFIED`) and SHALL NOT invoke `VisionDocumentReader`
   - valid NF-e XML uploaded → `VisionDocumentReader` called 0 times, `fields_locked?` true; photo with 44-digit `chave` resolved by `SefazConsulta` → `VisionDocumentReader` called 0 times, `fields_locked?` true
2. WHEN `PublicNfceConsulta`, `PhotoFields`, or `ReciboFields` already returns a complete triple (`amount_cents > 0`, `document_on`, `payee`) THEN `SupportingDocument` SHALL NOT invoke `VisionDocumentReader`; WHEN they miss or return an incomplete result (e.g., JPEG/PNG/WebP receipt, handwritten receipt, app receipt, or scanned PDF) THEN `SupportingDocument` SHALL invoke `VisionDocumentReader` and populate `kind`, `amount_cents`, `document_on`, `payee`, and `chave` with `fields_origin: "photo"` (`"Lido da foto"`)
   - JPEG receipt missed by `ReciboFields` → `VisionDocumentReader` called once, `fields_origin: "photo"`, `origin_stamp: "Lido da foto"`; PDF receipt with complete triple from `ReciboFields` → `VisionDocumentReader` called 0 times
3. WHEN `VisionDocumentReader::HttpClient` builds its request and parses the JSON response THEN the prompt SHALL instruct extracting **quem recebeu** (payee) and never **quem pagou** (payer) for receipts, AND the parser SHALL sanitize every field strictly into `Result` (rejecting invalid types as `nil`)
   - `amount_cents: 12500` → `12500`; `amount_cents: 125.5` (Float) or `0` or `-50` → `nil`; `document_on: "2026-08-14"` → `Date.new(2026, 8, 14)`; `document_on: "14/99/2026"` → `nil`; `kind: "outro"` → `nil`; `chave` with 43 digits → `nil`; `payee` over 200 chars → truncated/sanitized to `<= 200` chars; all fields sanitized to `nil` → `Miss`
4. WHEN `VisionDocumentReader` returns a partial `Result` (e.g., `amount_cents` and `document_on` present, `payee` nil) THEN `SupportingDocument.identify` SHALL populate the extracted fields with `fields_origin: "photo"` (`"Lido da foto"`) and leave missing fields blank for manual input; WHEN `VisionDocumentReader` returns a valid 44-digit `chave` and `SefazConsulta` has not yet been consulted for it THEN `SupportingDocument` SHALL invoke `SefazConsulta`
   - SEFAZ returns XML/Resumo for vision-read `chave` → fiscal fields win and lock (`ORIGIN_IDENTIFIED`); SEFAZ fails or org has no certificate → vision fields and `chave` remain populated and editable (`ORIGIN_PHOTO`)
5. IF `AI_VISION_API_KEY` is blank, OR the HTTP provider raises a network/timeout error, returns HTTP `429`/`500`, or returns malformed JSON THEN `VisionDocumentReader` SHALL return `Miss` without raising AND `SupportingDocument` SHALL fall back to manual typing (`ORIGIN_TYPED`, editable) without blocking intake
   - `AI_VISION_API_KEY` unset → no HTTP call, returns `Miss`; HTTP `500` → returns `Miss`, logs safe metadata only (no API key, no document bytes); `POST /supporting_documents` with typed values still succeeds (`302`)
6. WHEN an operator POSTs `/supporting_documents` with reviewed/edited `kind`, `amount`, `date`, and `payee` THEN `SupportingDocument#submit` SHALL persist the operator's submitted values and SHALL NOT call `VisionDocumentReader` to overwrite them

### S2: Single and batch preview UI with `"Lido da foto"` stamp and editable `Tipo` (P1)

Both single and batch intake show vision-extracted fields (full or partial) marked `"Lido da foto"`, let the operator switch `Tipo` whenever fields are not fiscal-locked, and save reviewed batch items atomically.

**Acceptance Criteria**

7. WHEN an operator uploads a photo or PDF via `POST /supporting_documents/identify` and vision extracts full or partial fields THEN `_insert_book` SHALL render the extracted fields with `"Lido da foto"` origin stamp, editable inputs, and `Incluir documento` enabled once `amount`, `date`, and `payee` are all present
8. WHEN a coordinator uploads files via `POST /supporting_documents/identify_batch` and vision extracts fields THEN the JSON response SHALL return `kind`, `amount`, `date`, `payee`, `chave`, `origin: "Lido da foto"`, and `locked: false` for each file; `_insert_lote` SHALL mark complete items `"pronto"` and partial items `"digitar"` with extracted fields pre-filled
9. WHEN preview fields are not fiscal-locked (`locked == false`) in either `_insert_book` (single) or `_insert_lote` (batch) THEN `Tipo` SHALL be an editable `<select>` (`Nota fiscal` / `Recibo`) that toggles `Chave de acesso` visibility (shown for `Nota fiscal`, hidden and cleared/ignored for `Recibo`) and submits the operator's chosen `kind`; WHILE `locked == true` (XML or identified SEFAZ), `Tipo` SHALL remain disabled/read-only
10. WHEN a coordinator submits `POST /supporting_documents/batch` with reviewed items (including an operator-switched `kind` and a `chave` on `nota_fiscal`) THEN `SupportingDocument.insert_batch` SHALL persist all ready items in a single transaction with their reviewed `kind`, `amount`, `date`, `payee`, and `chave` (nil when `recibo`)

### S3: Per-file batch fault isolation, documentation, and desktop/mobile UI verification (P1)

A single failing vision read never breaks the rest of a batch, optional environment variables are documented in both READMEs, and updated intake screens stay clean on desktop and mobile.

**Acceptance Criteria**

11. WHEN `POST /supporting_documents/identify_batch` processes multiple files and `VisionDocumentReader` raises an error or times out on one file THEN that file SHALL return `ok: true` with blank editable fields (`origin: "Digitado"`, `locked: false`) while all other files in the batch still return their extracted fields
12. `README.md` and `README.pt-BR.md` SHALL document `AI_VISION_API_KEY`, `AI_VISION_BASE_URL`, `AI_VISION_MODEL`, and `AI_VISION_TIMEOUT_SECONDS` as optional variables, stating that when unset the app falls back to local extraction and manual typing
13. WHEN `/supporting_documents` (single and batch editors displaying `"Lido da foto"` and the editable `Tipo` selector) is rendered at desktop (`1280x900`) and mobile (`390x844`) THEN all layouts SHALL have zero horizontal overflow (`scrollWidth <= innerWidth`)

## Out of scope

| Excluded | Why |
| --- | --- |
| Replacing deterministic XML parsing or SEFAZ lookup (identified or public NFC-e) | Explicitly excluded by issue #195 |
| Auto-saving documents without operator review when required fields are missing | Explicitly excluded by issue #195 |
| Pix receipt triage / 3-block AI monthly analysis (#200) or AI match/exception suggestions (#197) | Next issues in Bloco 2 after #195 |
| Locking in a permanent cloud AI vendor or adding vendor SDK gems | User deferred final AI provider choice until later |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| When AI vision runs in the extraction pipeline | Fallback only when XML, SEFAZ, public NFC-e QR, and local OCR/PDF (`PhotoFields`/`ReciboFields`) did not yield a complete triple | Keeps deterministic/local speed and zero API cost when local extraction already works | y |
| Partial vision extraction and `chave` handling | Populate partial fields for manual completion and trigger identified `SefazConsulta` when vision extracts a valid 44-digit `chave` | Minimizes manual typing and lets fiscal SEFAZ data win whenever available | y |
| `Tipo` editability during preview review | Editable `<select>` (`Nota fiscal` / `Recibo`) whenever `!fields_locked?`; disabled when locked by XML/SEFAZ | Lets operators fix misclassified documents before saving | y |
| Visual origin stamp for vision-read fields | Reuse `ORIGIN_PHOTO` with existing `"Lido da foto"` stamp (editable, no AI jargon in UI) | Keeps UI copy consistent with the Livro-caixa tone | y |
| AI provider abstraction | Provider-agnostic `VisionDocumentReader` port + OpenAI-compatible HTTP client via `Net::HTTP` (inactive when `AI_VISION_API_KEY` is unset) | Avoids vendor lock-in while remaining immediately configurable with OpenAI/Gemini-compatible endpoints | y |
| PDF page cap for vision requests | Convert and send at most the first `2` pages of a PDF via `PhotoPdf.png_pages` | Receipts and DANFEs put totals, dates, and payee on pages 1–2; avoids sending large multi-page PDFs to vision APIs | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- GitHub issue #195 ("Leitura assistida por IA de fotos e PDFs de documentos de suporte") - binding - scope, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
