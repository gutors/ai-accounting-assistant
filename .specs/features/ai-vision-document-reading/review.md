# Review — AI vision document reading (#195)

**Branch:** `feat/v2-bloco-2` (`main..0252199` + uncommitted 1-line `plan.md` status edit)
**Verdict:** **Changes requested** (small fix pass)

The core architecture, provider-agnostic `VisionDocumentReader` port, deterministic precedence, SEFAZ escalation, editable `Tipo` selector, batch fault isolation, README documentation, and desktop/mobile horizontal overflow checks are in good shape, and all targeted checks pass. However, live UI inspection surfaced two concrete bugs in the single-upload preview, there is one scope-boundary discrepancy on non-preview submits with missing required fields, `HttpClient#read` can raise `TypeError` on malformed JSON envelopes, and a few spec rules have blind spots that would pass even if broken.

## Checks executed

- `bin/rspec spec/models/vision_document_reader_spec.rb spec/models/supporting_document_vision_spec.rb spec/requests/supporting_documents_vision_spec.rb spec/system/document_lote_vision_spec.rb spec/requests/supporting_documents_identify_spec.rb spec/requests/supporting_documents_recibo_pdf_spec.rb spec/system/document_lote_include_spec.rb spec/system/document_lote_spec.rb spec/system/money_mask_spec.rb` → **134 passed (26.15s)**.
- `bin/rubocop` → **299 files inspected, no offenses detected**.
- `bin/erb_lint --lint-all` → **174 files linted, no errors**.
- **Live browser verification** (Cuprite/Chromium, `RAILS_ENV=test`, port `3016`, server stopped on exit, throwaway records created and deleted in `test` DB, `VisionDocumentReader.current` stubbed — dev DB untouched):
  - Coordinator batch editor (`_insert_lote`) at `1280x900` → `innerWidth: 1280, scrollWidth: 1280` (no overflow).
  - Coordinator batch editor (`_insert_lote`) at `390x844` → `innerWidth: 390, scrollWidth: 390` (no overflow).
  - Submitter single editor (`_insert_book`) at `1280x900` → `innerWidth: 1280, scrollWidth: 1280` (no overflow).
  - Submitter single editor (`_insert_book`) at `390x844` → `innerWidth: 390, scrollWidth: 390` (no overflow).
  - Interactive `Tipo` toggle in single editor (`Recibo` → `Nota fiscal` → `Recibo`) confirmed `#chave` becomes visible/enabled on `Nota fiscal` and hidden/disabled/cleared on `Recibo`.
  - No design captures exist for this feature (`plan.md` / request confirm none).

## Findings

### Medium

1. **Stale contradictory copy `"Foto · sem leitura nesta versão"` on vision-read receipts in single-upload preview**
   - **Where:** `app/views/supporting_documents/_insert_preview.html.erb:20`
   - **Evidence:**
     ```erb
     <p class="text-meta text-ink-soft"><%= identification.recibo? ? "Foto · sem leitura nesta versão" : identification.intake_arquivo %></p>
     ```
     Confirmed in live desktop (`1280x900`) and mobile (`390x844`) screenshots when a submitter uploads a receipt photo (`cheio.jpg`) read by vision: the left proof card shows `Maria Souza`, `"Foto · sem leitura nesta versão"`, and `R$ 120,00`, directly contradicting the right panel showing `"Lido da foto"` and all extracted fields. Note `spec/system/document_lote_spec.rb:270` explicitly asserts `not_to include("sem leitura nesta versão")` on the batch proof card.
   - **Why it matters:** Directly undermines issue #195 acceptance criterion ("Os campos lidos da imagem ficam claramente identificados como originados de imagem").
   - **Suggested fix:** Display `"Foto"` (or `"Lido da foto"`) when fields were extracted (`identification.fields_origin == SupportingDocument::ORIGIN_PHOTO` or extracted fields are present), reserving `"sem leitura nesta versão"` only for receipts where nothing was read — or drop the stale phrase entirely.

2. **`chaveWrap` renders malformed HTML attribute `class="&quot;hidden&quot;"`**
   - **Where:** `app/views/supporting_documents/_insert_book.html.erb:55`
   - **Evidence:**
     ```erb
     <div data-document-identify-target="chaveWrap"<%= " class=\"hidden\"" unless nf %> <%= "hidden" unless nf %>>
     ```
     Because ERB escapes `<%= ... %>`, verified via `bin/rails runner` and live DOM inspection in Cuprite:
     - `outerHTML` begins with `<div data-document-identify-target="chaveWrap" class="&quot;hidden&quot;" hidden="">`
     - `getAttribute('class')` returns `"\"hidden\""`.
   - **Why it matters:** Only hidden visually right now because the boolean `hidden` attribute is also rendered; `classList.toggle("hidden", !isNota)` adds a real `hidden` class next to a bogus `&quot;hidden&quot;` token. This line was directly modified in this diff.
   - **Suggested fix:** Use `class="<%= "hidden" unless nf %>"` (or `tag.div` / raw attribute without escaped quotes inside `<%= %>`).

3. **Non-preview `POST /supporting_documents` invokes vision and can auto-fill/auto-save missing required fields**
   - **Where:** `app/models/supporting_document/vision_fallback.rb:122`
   - **Evidence:**
     ```ruby
     preview_only || next_cents.nil? || next_cents == 0 || next_on.nil? || next_payee.blank?
     ```
     If an operator submits `POST /supporting_documents` (not `identify`) with a photo and leaves a required field blank (for instance `amount: ""`), `should_run_vision?` returns `true` and `apply_vision_fallback` fills the missing field from vision and persists the document instead of returning `MISSING_FIELDS` (`422`).
   - **Why it matters:** `plan.md` step 3 does list this condition (`either preview_only or any of amount/date/payee is still blank`), so the code matches the plan — but the issue #195 request explicitly lists under **Fora de escopo**: *"Salvar documentos automaticamente sem revisão quando faltarem campos obrigatórios."*
   - **Suggested fix:** Either restrict `should_run_vision?` to `preview_only` (so operators always review vision values in preview before saving), or explicitly confirm with the user that direct-insert callers are expected to auto-fill missing fields via vision.

### Low

4. **`VisionDocumentReader::HttpClient#read` does not guard malformed JSON envelopes, `Net::ProtocolError`, or schemeless `AI_VISION_BASE_URL`**
   - **Where:** `app/models/vision_document_reader.rb:104-109, 180-189`
   - **Evidence:**
     - `envelope = JSON.parse(body.to_s)` followed directly by `envelope.dig("choices", 0, "message", "content")` raises `TypeError` when the provider returns valid JSON such as `{"choices": "oops"}`, `{"choices": [123]}`, or `[1, 2, 3]`.
     - `Net::ProtocolError` (e.g., `Net::HTTPBadResponse`) and `ArgumentError` (e.g., `AI_VISION_BASE_URL="localhost:1234/v1"` missing `http://`) are not in the `rescue` list.
   - **Impact:** Inside `SupportingDocument`, `read_vision_safely` rescues `StandardError`, so intake does not break; direct callers of `VisionDocumentReader::HttpClient#read` will raise instead of returning `Miss`.
   - **Suggested fix:** Check `return Miss.new unless envelope.is_a?(Hash)` and guard `dig` types (or rescue `TypeError`, `Net::ProtocolError`, `ArgumentError` in `HttpClient#read`).

5. **Partial vision reads stamp `"Lido da foto"` even under blank fields**
   - **Where:** `app/views/supporting_documents/_insert_book.html.erb:37,45,53` and `app/javascript/controllers/document_lote_controller.js:422-425`
   - **Evidence:** Verified in both editors with `parcial.jpg` (`amount: "75,00"`, `date: "2026-08-12"`, `payee: ""`): all three inputs display `"Lido da foto"`, including the empty `Favorecido` input that actually needs manual typing.
   - **Impact:** Mildly misleading UX on partial extraction (driven by the single model-level `fields_origin` column). Consider showing `"Lido da foto"` only on populated fields and `"Digitado"` or blank on missing ones during preview.

6. **Single-upload `document_identify_controller.js#typed` enables `Incluir documento` for `amount = "0,00"`**
   - **Where:** `app/javascript/controllers/document_identify_controller.js:90-97`
   - **Evidence:** Verified in browser: setting `#amount` to `"0,00"` with `date` and `payee` filled leaves submit enabled (`disabled == false`), because it checks `amount.value` truthiness rather than `/[1-9]/.test(amount.value)` as `document_lote_controller.js:495` does. Server still rejects with `422`.

7. **`PhotoPdf.png_pages` converts every PDF page before slicing `.first(2)`**
   - **Where:** `app/models/vision_document_reader.rb:118` and `app/models/photo_pdf.rb:44`
   - **Evidence:** `Open3.capture3(binary, "-png", "-r", "150", input, prefix)` renders all pages of a PDF before Ruby discards pages 3+ via `.first(MAX_PDF_PAGES)`. Output sent to the API respects the 2-page cap, but large multi-page PDFs waste CPU and temp disk. Consider accepting an optional `max_pages:` parameter and passing `-f 1 -l #{max_pages}` to `pdftoppm`.

8. **Pre-existing / minor:** `document_lote_controller.js:424` does not disable `select#kind` when `item.status` is `"error"` or `"identifying"`, so changing the dropdown visually moves it even though `kindChanged()` ignores it. Also on mobile (`390x844`), the green border on `.lote-row.is-selected` sits flush against the text (pre-existing CSS, unchanged in this diff).

## Rule-by-rule test strength audit

| Criterion | Test coverage | Would it fail if the rule were wrong? |
| --- | --- | --- |
| 1. XML / identified SEFAZ locked, vision skipped | `spec/models/supporting_document_vision_spec.rb:12,20` | **Yes** for XML and `SefazConsulta::Xml`. **Gap:** `SefazConsulta::Resumo` skipping vision is not directly asserted. |
| 2. Skip vision when `PublicNfceConsulta`, `PhotoFields`, or `ReciboFields` complete; fallback otherwise | `supporting_document_vision_spec.rb:33,48` | **Partial.** Would fail for `PhotoFields`/`ReciboFields` and JPEG receipt fallback. **Gap:** **`PublicNfceConsulta` skipping vision is NOT tested** — deleting `public_fields.present?` from `should_run_vision?` would pass all vision specs. Incomplete local extraction triggering vision is also not tested. |
| 3. Receipt **quem recebeu** prompt + strict sanitization | `spec/models/vision_document_reader_spec.rb:60,127` | **Partial.** Prompt text, invalid `kind`, float/zero/negative `amount_cents`, invalid `date`, >200 char/blank `payee`, 43-digit `chave`, and all-invalid → `Miss` would fail if broken. **Gap:** **valid 44-digit `chave` acceptance (and non-digit stripping) is NOT tested** — if `sanitize_chave` always returned `nil`, the spec would still pass. String `amount_cents`, lower timeout clamp (`1`), and fenced ```` ```json ```` stripping are also untested. |
| 4. Partial extraction + 44-digit `chave` SEFAZ escalation | `supporting_document_vision_spec.rb:69,88,110` | **Yes** for partial fields, `SefazConsulta::Xml` escalation, and no-cert fallback. **Gap:** `SefazConsulta::Resumo` escalation and org-with-cert-but-SEFAZ-error fallback are not directly asserted. |
| 5. Blank API key / HTTP 429 / 500 / timeout / malformed JSON → `Miss`, safe logs, manual fallback | `vision_document_reader_spec.rb:51,167`; `supporting_document_vision_spec.rb:130` | **Yes** for listed cases. **Gap:** non-Hash JSON / malformed `choices` envelope is untested (and currently raises `TypeError`, see #4). No request spec verifies `POST /supporting_documents` `302` with typed values when vision is actively failing. |
| 6. Operator edits on save not overwritten by vision | `supporting_document_vision_spec.rb:142` | **Yes** when all 3 fields are provided. **Gap:** does not cover blank-field direct POST (see #3). |
| 7. `_insert_book` full/partial vision fields, `"Lido da foto"`, submit gating | `spec/requests/supporting_documents_vision_spec.rb:24,50` | **Partial.** Request assertions catch initial render values and disabled state. **Gap:** no system spec exercises `_insert_book` Stimulus interactions (`kindChanged`, `typed`), and tests miss #1 (`"Foto · sem leitura nesta versão"`), #2 (`class="&quot;hidden&quot;"`), and #6 (`0,00` enables submit). |
| 8. `identify_batch` JSON + `_insert_lote` `"Pronto"` / `"Digitar"` | `supporting_documents_vision_spec.rb:83`; `spec/system/document_lote_vision_spec.rb` | **Yes.** |
| 9. Unlocked `Tipo` `<select>` toggles `Chave`; locked stays disabled | `supporting_documents_vision_spec.rb:24,72`; `document_lote_vision_spec.rb` | **Yes** for batch UI and locked XML. Single UI interactive toggle is untested by RSpec (manually verified in Cuprite during this review). |
| 10. `POST /supporting_documents/batch` saves switched `kind` and clears `chave` on `recibo` | `supporting_documents_vision_spec.rb:132`; `document_lote_vision_spec.rb` | **Yes.** |
| 11. Per-file batch fault isolation | `supporting_documents_vision_spec.rb:167` | **Yes.** |
| 12. `README.md` and `README.pt-BR.md` document the 4 optional env vars | Inspected git diff | **Yes.** Both list `AI_VISION_API_KEY`, `AI_VISION_BASE_URL`, `AI_VISION_MODEL`, and `AI_VISION_TIMEOUT_SECONDS` as optional with fallback explanation. |
| 13. Zero horizontal overflow at `1280x900` and `390x844` | Verified live in Cuprite during this review | **Yes.** Both `_insert_lote` and `_insert_book` measured `scrollWidth <= innerWidth` on both viewports. |

## Recommended fix pass scope

1. Fix `_insert_preview.html.erb:20` so receipts with extracted fields do not say `"Foto · sem leitura nesta versão"`.
2. Fix `_insert_book.html.erb:55` escaped quotes (`class="<%= "hidden" unless nf %>"`).
3. Restrict `VisionFallback#should_run_vision?` to `preview_only` (or confirm with the user if blank-field direct POST auto-fill is intentional despite issue #195's out-of-scope clause).
4. Guard `VisionDocumentReader::HttpClient#read` against non-Hash JSON / malformed `choices` (`TypeError`), `Net::ProtocolError`, and `ArgumentError`.
5. Add missing spec assertions for: `PublicNfceConsulta` skipping vision, valid 44-digit `chave` sanitization (with non-digits stripped), `SefazConsulta::Resumo` escalation/skip, and malformed JSON envelope returning `Miss`.
6. Optional polish: blank-field origin stamp on partial reads, `/[1-9]/` check in `document_identify_controller.js#typed`, and `-f 1 -l 2` in `PhotoPdf.png_pages`.
