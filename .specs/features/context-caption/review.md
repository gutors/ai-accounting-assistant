# Review — Context caption on supporting documents (#201)

- **Branch / commits reviewed:** `feat/v2-bloco-1`, commits `5a41226`, `10b92c1`, `fc4fa86` (after `5d10abc`) + uncommitted `**Review:** sent at fc4fa86` line in `.specs/features/context-caption/plan.md`
- **Verdict:** **Needs fixes** (1 functional bug in `document_lote_controller.js`; 1 test coverage gap on Criterion 14 and `PATCH` boundary cases)

---

## Problems found

### 1. Functional bug — `batch_caption` is silently lost when a 2+ file batch shrinks to 1 remaining item, and leaks as stale state if another file is added later

- **Where:** `app/javascript/controllers/document_lote_controller.js:229-243`, `app/javascript/controllers/document_lote_controller.js:259-279`
- **Evidence:**
  - `loteSheet()` returns `this.items.length >= 2` (line 277).
  - `render()` only clears `this.batchCaption` and `this.batchCaptionTarget.value` when `this.items.length === 0` (lines 263–271). When `this.items.length === 1`, it only hides `this.batchCaptionWrapTarget.hidden = !this.loteSheet()` (line 272).
  - `postOne(item)` only appends `batch_caption` when `this.loteSheet() && this.batchCaption.trim()` (line 231).
- **Reproducible failure paths:**
  1. **Mixed batch (e.g. 1 ready XML + 1 photo needing manual fields) or `Incluir este` on 1 of 2 files:** Coordinator queues 2 files, types `"Pgto Cesar 2 notas"` in `Legenda do lote (opcional)`, and clicks `Incluir prontos (1)` (or `Incluir este` on file 1). File 1 is persisted with `"Pgto Cesar 2 notas"`. Now 1 file remains (`this.items.length === 1`): `Legenda do lote` disappears, the remaining item's `Legenda de contexto` is still blank, and clicking `Incluir documento` sends `postOne` with `loteSheet() === false`, persisting `context_caption: nil` on the second file of the batch.
  2. **Stale caption reuse:** After shrinking from 2 files to 1 (via `Incluir este`, partial `Incluir prontos`, or `Retirar`), `this.batchCaption` and the hidden `#batch_caption` input still hold the old string. Adding another file brings `this.items.length` back to `2` and resurfaces the old `batch_caption`.
- **Expected fix:** When a batch transitions from `>= 2` items down to `1` item (e.g. after `includeReady`, `postOne`, or `removeSelected`), either promote a non-blank `this.batchCaption` into the single remaining item's `contextCaption` if blank and clear `this.batchCaption` + `batchCaptionTarget.value`, or explicitly define/handle the transition and cover it with a system spec in `spec/system/context_caption_lote_spec.rb`.

### 2. Test coverage gaps — Criterion 14 open upload editors and `PATCH` boundary cases

- **Where:** `spec/system/context_caption_display_spec.rb:124-153` and `spec/requests/supporting_documents_context_caption_spec.rb:130-228`
- **Evidence:**
  1. **Criterion 14 (`spec/system/context_caption_display_spec.rb:124-153`):** Plan Criterion 14 requires zero horizontal overflow at `1280x900` and `390x844` on `/supporting_documents` (`coordinator batch + submitter single`), `/supporting_documents/:id/edit`, `/months/2026-05`, and `/months/2026-05/matches`. In the spec, `/supporting_documents` is visited in its initial collapsed state (no files attached to `_insert_lote`, so `batchCaptionWrap` and the batch editor are `hidden`; no file identified or 422 echo on `_insert_book`, so `#fields` with `context_caption` is `hidden`). CSS inspection shows `max-w-[36rem]` / `max-w-[28rem]` + `w-full`, which should fit cleanly at `390x844`, but the test does not actually exercise the open upload forms.
  2. **Criterion 4 & Surface (`PATCH /supporting_documents/:id`):** Implementation handles all of these correctly, but `spec/requests/supporting_documents_context_caption_spec.rb` and `spec/models/supporting_document_context_caption_spec.rb` do not test:
     - coordinator updating `context_caption` on a document belonging to an **open** month (only no-month and closed-month are tested);
     - `PATCH` with `context_caption` over 500 characters returning `422` (`Legenda de contexto pode ter no máximo 500 caracteres`);
     - clearing `context_caption` to blank on a `"web"` document via `PATCH`;
     - owning submitter `PATCH` when `month_id` is present (`422` `HAS_MONTH`);
     - other-organization coordinator `PATCH` (`404`) and unauthenticated `PATCH` (`302 /login`).

---

## Request check (sentence by sentence)

| Request requirement | Status | Evidence |
| --- | --- | --- |
| Separate field (`Legenda de contexto` / `context_caption`), kept separate from coordinator's formal `Observação` | Pass | `db/migrate/20261015120000_add_context_caption_and_intake_channel_to_supporting_documents.rb`, `app/models/supporting_document/context_caption.rb`, `app/models/summary_spreadsheet.rb:131` (unchanged, reads `observation` only). |
| Editable while document is editable by operator; read-only origin caption when from external channel (WhatsApp) | Pass | `app/models/supporting_document/context_caption.rb:13-57`, `app/controllers/supporting_documents_controller.rb:85-106`, `app/views/supporting_documents/edit.html.erb:87-90`. `intake_channel` cannot be spoofed via HTTP params (`create`, `batch`, `update` never read `params[:intake_channel]`). |
| Keep current flow per role (single upload with caption for submitter; batch with group + per-item caption for coordinator) | Partial (see Problem 1) | Submitter uses `_insert_book.html.erb` (`POST /supporting_documents`); coordinator uses `_insert_lote.html.erb` (`POST /supporting_documents/batch`; submitter gets `404`). Partial batch shrinkage has Problem 1. |
| Issue #201 AC 1: Optional short caption on single and batch uploads | Partial (see Problem 1) | Works on single (`_insert_book` and 1-file `_insert_lote`) and full 2+ batch (`Incluir prontos`); breaks on `2 -> 1` batch shrinkage. |
| Issue #201 AC 2: Visible in document detail and suggestion/match review without overwriting XML/SEFAZ fiscal fields | Pass | Rendered in `_sem_mes.html.erb:25-27`, `edit.html.erb:87-90`, `months/show.html.erb:198-200`, `matches/_workspace.html.erb:39-41` (cloned into `selectedDocuments` by `month_match_controller.js:125`), and `matches/_completed.html.erb:23`. Authorized XML (`supporting_document.rb:339-380`) and `SefazConfirm` (`sefaz_confirm.rb:27-28,44-45`) preserve both fiscal fields and `context_caption`/`intake_channel`. |
| Issue #201 AC 3: Future channels (WhatsApp) automatically preserve original message caption in same field | Pass | `SupportingDocument.insert` accepts `context_caption:` and `intake_channel:`; `"whatsapp"` persists read-only with label `Legenda original (WhatsApp)`. |
| Issue #201 AC 4: AI analysis layer (#197 and review screen) consumes caption | Deferred by approved plan | No AI analysis layer exists yet; approved `plan.md` explicitly scopes #197/#200 out of #201 and locks the `document.context_caption` + `intake_channel` contract for them. |
| Issue #201 Out of scope: Do not alter `Match#observation` lesser-sum mandatory rule | Pass | `app/models/match.rb` untouched; request spec confirms `422` `Match::LESSER` when sum of documents < payment with blank observation. |

---

## Rule & test audit (Criteria 1–14)

For each rule in `.specs/features/context-caption/plan.md`, checked whether its tests would fail if the rule were wrong:

| Criterion | Implementation | Would the test fail if the rule were wrong? |
| --- | --- | --- |
| **C1** (trim, `"web"` default, blank→`nil`, 500 ok / 501→`422`, separate from `observation`, invalid channel rejected) | `context_caption.rb:27-57`, `supporting_document.rb:40,79-80` | **Yes.** Model spec (`supporting_document_context_caption_spec.rb:34-73`) asserts exact trimmed value, `CHANNEL_WEB`, `observation.nil?`, whitespace→`nil`, 500 vs 501 boundary + exact message, and `"telegram"` rejection. Request spec (`supporting_documents_context_caption_spec.rb:46-88`) asserts coordinator, submitter, unauth `302 /login`, 500 vs 501 HTTP `422`. |
| **C2** (authorized XML preserves `context_caption` and locked XML `amount_cents`/`document_on`/`payee`) | `supporting_document.rb:339-380,429-465` | **Yes.** Model (`:76-99`) and request (`:90-111`) specs pass conflicting typed `amount`/`date`/`payee` with an authorized XML + `context_caption` and assert XML fiscal values + `fields_origin == "uploaded_xml"` + caption persisted. |
| **C3** (single-upload `422` echoes typed `context_caption` in `_insert_book`) | `_insert_book.html.erb:10,62-64`, `supporting_documents_controller.rb:192-203` | **Yes.** Request spec (`:113-127`) triggers `422` (blank amount) and parses HTML to assert `textarea#context_caption` contains `"Pgto Cesar 3 notas"`. (Turbo stream refusals preserve the existing DOM input via `render_refusal_streams`.) |
| **C4** (PATCH `"web"` updates `context_caption` without touching `observation` or locked XML fields; closed month → `422 Mês fechado`) | `supporting_document.rb:147-150,405-412`, `context_caption.rb:41-56`, `supporting_documents_controller.rb:94` | **Mostly yes** (with gaps noted in Problem 2). Model (`:102-137`) tests XML-locked web doc update + closed month guard; request (`:131-193`) tests coordinator no-month, owning submitter no-month, non-owner submitter `404`, and closed month `422`. Missing explicit tests for open-month coordinator edit, PATCH >500 chars, clearing caption, submitter with month `422`, other-org `404`, and unauth `PATCH`. |
| **C5** (`"whatsapp"` read-only on `edit` with `Legenda original (WhatsApp)`, PATCH caption → `422`, PATCH `observation` → `302` preserving caption) | `context_caption.rb:13-22,41-48`, `edit.html.erb:87-90` | **Yes.** Model (`:140-165`) asserts locked helper, label, rejection on both changing and blanking caption, and `observation` update preserving caption+channel. Request (`:195-227`) asserts label, `disabled` attribute, editable `observation`, `422` + exact message on caption PATCH, and `302` on observation PATCH. |
| **C6** (`confirm_identified_sefaz` preserves `context_caption` and `intake_channel`) | `sefaz_confirm.rb:27-28,44-45` | **Yes.** Model spec (`:168-219`) tests both `SefazConsulta::Xml` (`whatsapp`) and `SefazConsulta::Resumo` (`web`), reloads from DB, and asserts updated fiscal fields plus preserved `context_caption` and `intake_channel`. |
| **C7** (`SummarySpreadsheet` outputs `observation` only, never `context_caption`) | `summary_spreadsheet.rb:131` (unchanged) | **Yes.** Model spec (`:222-259`) parses the generated `.xlsx` workbook for both populated and `nil` `observation` and asserts `Observação` cell value AND that `sheet_text` never contains the `context_caption`. |
| **C8** (`insert_batch` / `POST /supporting_documents/batch` fallback + per-item override, >500 → `422` & 0 persisted, submitter → `404`) | `insert_batch.rb:5-40`, `supporting_documents_controller.rb:3,68-81` | **Yes.** Model (`:262-320`) and request (`:230-303`) specs prove fallback, override, `intake_channel: "web"`, >500 rejection with `SupportingDocument.count == 0`, submitter `404`, and unauth `302 /login`. |
| **C9** (coordinator queues 2+ files in `_insert_lote`, `Legenda do lote` + per-item `Legenda de contexto`, `Incluir prontos`) | `_insert_lote.html.erb:12-16,62-65`, `document_lote_controller.js` | **Yes for the happy path; misses Problem 1.** System spec (`context_caption_lote_spec.rb:6-29`) runs in Cuprite with 2 XMLs, sets batch caption + 2nd item override, clicks `Incluir prontos (2)`, and asserts DB captions. Does not test partial `Incluir prontos` / `Incluir este` / `Retirar` down to 1 item. |
| **C10** (coordinator queues 1 file in `_insert_lote`, hides `Legenda do lote`, persists `Legenda de contexto` on `Incluir documento`) | `_insert_lote.html.erb`, `document_lote_controller.js:272` | **Yes.** System spec (`context_caption_lote_spec.rb:31-46`) asserts `has_no_field("Legenda do lote (opcional)")`, fills `Legenda de contexto (opcional)`, clicks `Incluir documento`, and asserts DB record. |
| **C11** (`GET /supporting_documents` `Sem mês` shows `Legenda: ...` separated from `observation`) | `_sem_mes.html.erb:25-30`, `application.css:661-666` | **Yes.** Request spec (`:306-331`) tests both coordinator and submitter and asserts `[data-document-caption]` equals `"Legenda: Pgto Cesar 3 notas"` and excludes `observation`. |
| **C12** (`GET /months/2026-05` `Documentos sem casamento` shows `Legenda: ...`) | `months/show.html.erb:197-200` | **Yes.** Request spec (`:333-351`) confirms accounts, visits month page, and asserts `li[data-row='pool-document'] [data-document-caption]`. |
| **C13** (`GET /months/2026-05/matches` picker, `Documentos selecionados` incl. suggestions, `Casamentos confirmados` `Ver detalhes`; lesser-sum rule unchanged) | `matches/_workspace.html.erb:39-41`, `matches/_completed.html.erb:23`, `month_match_controller.js:125` | **Yes.** Request spec (`:353-411`) verifies picker HTML, `.match-details`, and `Match::LESSER` `422`. System spec (`context_caption_display_spec.rb:52-91`) runs in Cuprite and asserts caption in auto-selected suggestion (`selectedDocuments`), in expanded picker, after selecting an extra doc, and in expanded `Ver detalhes` after confirming the match. |
| **C14** (desktop `1280x900` and mobile `390x844` zero horizontal overflow with long `context_caption`) | `application.css:661-666`, `matches.css:24,67` (compiled in `app/assets/builds/tailwind.css`) | **Partially (see Problem 2).** System spec (`context_caption_display_spec.rb:93-154`) verifies zero overflow + unique DOM IDs at `1280x900` and `390x844` across all 5 routes for both roles with a 500-char unbroken caption, including expanded match picker and `Ver detalhes`, but does not open the `_insert_lote` or `_insert_book` editors during the overflow check. |

---

## Verification executed

- **Linters:** `bin/rubocop` (292 files, 0 offenses) and `bin/erb_lint --lint-all` (174 files, 0 errors) — both passed.
- **Feature specs:** `bin/rspec spec/models/supporting_document_context_caption_spec.rb spec/requests/supporting_documents_context_caption_spec.rb spec/system/context_caption_lote_spec.rb spec/system/context_caption_display_spec.rb` — **37 passed, 0 failed** (includes headless Chrome Cuprite system specs).
- **Full suite:** `bin/rspec` — **2,267 examples, 1 failure**. The sole failure is pre-existing and unrelated to this branch (`spec/bin/check_file_tokens_spec.rb:52`, line-wrap mismatch on `"Do not use\ngit commit --no-verify"` in `bin/check-file-tokens`).
- **Captures & live browser check note:** No capture images exist under `.specs/features/context-caption/`. An attempt to create a throwaway copy of the Postgres database (`ai_accounting_assistant_verify_caption`) to boot a separate local server for interactive browser inspection was blocked because the unsandboxed `dropdb`/`createdb` permission prompt timed out without user response; per policy, the command was not retried or bypassed, and the development database was not touched. Visual/DOM verification therefore relies on code/CSS/compiled-Tailwind inspection and the Cuprite headless Chrome system specs run above.
