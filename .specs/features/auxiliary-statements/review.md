# Review — Auxiliary statements (`feat/v2-bloco-1`, `c05dd3a..024bc0f`)

## Verdict: PASS WITH MINOR FINDINGS (fix pass recommended)

All requirements from `request.md` (user session answers, Issue #199, Option 3 + expected list in `/setup`) and all 17 acceptance criteria, Surface contracts, and Landing one-way doors in `.specs/features/auxiliary-statements/plan.md` are implemented cleanly across the 3 slice commits (`8b159a1`, `17ed114`, `024bc0f`). No blockers or security/scoping defects were found.

Four small code/HTML issues and a few secondary test gaps are listed below for the fix pass, along with a note on the live browser inspection limitation.

## Checks run

- `bin/rubocop`: 286 files inspected, 0 offenses.
- `bin/erb_lint --lint-all`: 174 files linted, 0 errors.
- `bin/rspec spec/models/auxiliary_statement_spec.rb spec/models/bank_account_spec.rb spec/models/month_package_spec.rb spec/requests/auxiliary_statements_spec.rb spec/requests/bank_accounts_spec.rb spec/system/auxiliary_statements_spec.rb`: 80 passed, 0 failures.
- Full `bin/rspec`: 2,226 examples, 2,225 passed, 1 unrelated pre-existing failure in `spec/bin/check_file_tokens_spec.rb:52` (`bin/` was not touched in `c05dd3a..HEAD`).
- **Live browser verification note:** Starting a throwaway DB copy (`dropdb`/`createdb`) and opening `http://127.0.0.1:3098` via `chrome-devtools` were blocked because the interactive permission prompts timed out waiting for user approval. The temporary Puma server was stopped immediately and `ai_accounting_assistant_development` was never modified. Real headless Chromium rendering at `1280x900` and `390x844` was exercised via `spec/system/auxiliary_statements_spec.rb` (Cuprite), and `app/assets/builds/tailwind.css` was verified to contain the compiled `.aux-fold` and `.ledger-aux` rules. Manual screenshot comparison against `.impeccable/mocks/auxiliary-statements.html` (marked non-binding in `plan.md`) remains unverified visually in a live tab.

## Findings

### 1. [Bug — Medium] Renaming a bank account duplicates an already-attached expected auxiliary slot

- **Evidence:** `app/models/auxiliary_statement.rb:72-86` (`AuxiliaryStatement.slots_for`).
- **Problem:** `slots_for` deduplicates expected labels from active bank accounts solely against `seen_slugs = persisted.map(&:package_slug).to_set`. Because `package_slug` embeds `bank_account.slug` at attach time and is not updated when `BankAccount#name` is edited in `/setup`, renaming a bank account after attaching one of its expected auxiliary PDFs makes `package_slug_for(label: expected_label, bank_account: account)` differ from the persisted `package_slug`. On the open month, the same label then renders **twice** for that account — once as `Esperado` and once as `Anexado` — violating Criterion 15 ("no duplicate row").
- **Suggested fix:** Also build `seen_account_slugs = persisted.filter_map { |s| [ s.bank_account_id, s.slug ] if s.bank_account_id }.to_set` in `slots_for` and skip an expected slot when `seen_slugs.include?(expected_package_slug) || seen_account_slugs.include?([ account.id, slug_for(expected_label) ])`. Add a model test for renaming the account after attaching an expected PDF.

### 2. [HTML validity — Low-Medium] Duplicate DOM `id` attributes across auxiliary rows

- **Evidence:** `app/views/months/_auxiliary_statements.html.erb:68,85,86,94`.
- **Problem:** Inside `@auxiliary_slots.each`, `file_field_tag :pdf`, `hidden_field_tag :label, slot.label`, and `hidden_field_tag :bank_account_id, slot.bank_account.id` omit `id: nil`. Rails emits duplicate `id="pdf"`, `id="label"`, and `id="bank_account_id"` on every auxiliary row (and colliding with `id="pdf"` / `id="bank_account_id"` already rendered in `app/views/months/_statement_row.html.erb:33-34`).
- **Suggested fix:** Pass `id: nil` to those per-row `hidden_field_tag` and `file_field_tag` calls.

### 3. [Responsive layout — Low] Unbroken long labels can cause horizontal overflow on mobile

- **Evidence:** `app/views/months/_auxiliary_statements.html.erb:31` (`<p class="font-medium"><%= slot.label %></p>`), `app/views/setup/_banks.html.erb:21` (`Auxiliares esperados: ...`), `app/models/auxiliary_statement.rb:3` (`MAX_LABEL_LENGTH = 100`), `app/models/bank_account.rb:2` (`EXPECTED_AUXILIARY_MAX_LENGTH = 100`).
- **Problem:** `[data-cell="file"]` uses `min-w-0` + `truncate`, but the label cell and `/setup` expected-list text do not set `break-words` / `overflow-wrap: anywhere`. An unbroken label near the 100-character limit can push `scrollWidth > innerWidth` on a `390x844` mobile viewport (Criterion 17).
- **Suggested fix:** Add `break-words` (or `overflow-wrap: anywhere` in `auxiliary_statements.css` / `_banks.html.erb`) on the label cell and expected-list paragraph.

### 4. [UI preview — Low] Drive path preview ignores main-statement collision suffix

- **Evidence:** `app/models/auxiliary_statement.rb:99-101` (`package_path`) vs `app/models/month_package.rb:59-66` (`auxiliary_statement_path`).
- **Problem:** If an unlinked auxiliary statement has a `package_slug` matching a main `BankStatement`'s `bank_account.slug`, `MonthPackage` disambiguates it to `extratos/extrato-<package_slug>-aux-<id>.pdf`, whereas `months/_auxiliary_statements.html.erb:49` still displays `extratos/extrato-<package_slug>.pdf`. Minor edge case (Criterion 2 specifies `extratos/extrato-<package_slug>.pdf`), worth aligning only if exact preview parity on collision is wanted.

### 5. [Test coverage gaps — Low] Untested secondary branches

Every primary rule in Criteria 1–17 has a test that would fail if the rule were broken, except these secondary branches:

- `PATCH /months/:year_month/auxiliary_statements/:id` (`spec/requests/auxiliary_statements_spec.rb:151-185`): no request spec exercises updating `bank_account_id` (clearing to `Geral do mês`, or `404` when passing another organization's `bank_account_id` on one's own auxiliary statement) or `422` when renaming into a duplicate `package_slug` of another auxiliary statement in the same month.
- `POST /bank_accounts` & `PATCH /bank_accounts/:id` (`spec/requests/bank_accounts_spec.rb:302-342`, `spec/models/bank_account_spec.rb:101-144`): no request spec tests submitting `expected_auxiliary_statements` as an array (listed in Surface) or asserts that the `422` error notice (`@bank_account_error`) is rendered on `/setup` when an item exceeds 100 characters; no model test covers unslugifiable expected labels such as `"---"`.
- `spec/system/auxiliary_statements_spec.rb`: covers 1-click `+` attach, delete back to `Esperado`, and desktop/mobile overflow, but does not exercise the inline replace (`pencil`) upload or the expanded `Adicionar extrato auxiliar` form on mobile `390x844`.

## Request & Spec Coverage Matrix

| Source / Criterion | Status | Evidence & Test Strength |
| --- | --- | --- |
| Request: optional bank account link (`Geral do mês` or account) | Met | `bank_account_id` nullable FK; `Slot#account_name`; `<select>` in `_auxiliary_statements.html.erb:119`; proven in `auxiliary_statement_spec.rb:66` and `requests/auxiliary_statements_spec.rb:74-90`. |
| Request: `/setup` list of expected auxiliaries, non-blocking | Met | `bank_accounts.expected_auxiliary_statements` `string[]`; textarea in `setup/_banks.html.erb:57-66`; `Month#close_blocker` unaffected; proven in `bank_account_spec.rb:101-144`, `requests/bank_accounts_spec.rb:302-342`, `requests/auxiliary_statements_spec.rb:396-411`. |
| Request: always visible near `Contas bancárias` (before/after `Iniciar fechamento`, read-only closed) + Option 3 collapsible fold | Met | Rendered directly after `Contas bancárias` in `months/show.html.erb:83`; `<details id="month-auxiliary-statements" class="aux-fold">` collapsed when empty, auto-open when slots exist or error; proven in `requests/auxiliary_statements_spec.rb:21-42,216-238,352-394`. |
| Issue #199: attach, view, replace, remove >=1 PDFs; no CSV/XLSX; 0 movements; `extratos/` slugified; preserved & restored | Met | Full CRUD + Active Storage link (`url_for(auxiliary.pdf)`), zero `Inflow`/`Payment` rows, `SummarySpreadsheet` untouched, `MonthPackage` close + restore verified with exact bytes. Out-of-scope PDF parsing omitted. |
| C1 (collapsed empty before & after confirmation, `.month-fold` count intact) | Met | `requests/auxiliary_statements_spec.rb:21` fails if `.month-fold` reused, `open` set when empty, wrong DOM order, or missing before confirmation. |
| C2 (attach linked/general PDF, 0 movements, toast, link, Drive preview) | Met | `requests/auxiliary_statements_spec.rb:44` + `auxiliary_statement_spec.rb:43,66` assert persistence, `Inflow.count == 0`, `Payment.count == 0`, toast, link `GET`, and `package_path`. |
| C3 (`422` validation matrix + closed month + `[open]` fold) | Met | `requests/auxiliary_statements_spec.rb:93` + `auxiliary_statement_spec.rb:80-177` assert exact messages, boundaries (`10_485_760` vs `10_485_761`, `100` vs `101`), duplicates, closed month, and 0 persisted rows. |
| C4 (`PATCH` replace PDF/metadata; `422` keeps previous PDF) | Met (minor test gap #5) | `requests/auxiliary_statements_spec.rb:151` + `auxiliary_statement_spec.rb:179-225` verify replacement, toast, and previous PDF bytes preserved on CSV and closed month. |
| C5 (`DELETE` removes record + purges blob; `422` on closed) | Met | `requests/auxiliary_statements_spec.rb:187` + `auxiliary_statement_spec.rb:227-252` assert `ActiveStorage::Blob.exists?(blob_id) == false` on open and record/PDF kept on closed. |
| C6 (closed month read-only with clickable PDF links) | Met | `requests/auxiliary_statements_spec.rb:216` asserts link present and attach/replace/delete forms/inputs absent. |
| C7 (auth `302` `/login`, submitter `404`, other-org `404`) | Met (minor test gap #5) | `requests/auxiliary_statements_spec.rb:240` asserts all 3 verbs across unauthenticated, submitter, and other-org month/account/auxiliary. |
| C8 (`DELETE /months/:year_month` discards never-sent month with auxiliaries) | Met | `Month#discard_never_sent` purges and destroys auxiliaries before `destroy!`; `requests/auxiliary_statements_spec.rb:298` + `auxiliary_statement_spec.rb:254` would fail on FK/`restrict_with_exception` if omitted. |
| C9 (`SummarySpreadsheet` 0 rows from auxiliaries) | Met | `auxiliary_statement_spec.rb:269` parses generated `.xlsx` via `RubyXL` and asserts 0 Recebimentos, empty Custos, and label absent. |
| C10 (`MonthPackage` paths, prefix dedup, main-statement collision disambiguation) | Met | `month_package_spec.rb:88-136` + `auxiliary_statement_spec.rb:21-41` assert exact paths and byte payloads for all 4 cases. |
| C11 & C12 (`POST close` & `POST restore` send auxiliaries to Drive writer, preserved on closed month) | Met | `requests/auxiliary_statements_spec.rb:310-350` assert fake Drive writer receives exact bytes on both close and restore and records stay persisted. |
| C13 (`/setup` multi-line list normalization, display, edit prefill, >100 `422`, blank `[]`) | Met (minor test gap #5) | `bank_account_spec.rb:101-144` + `requests/bank_accounts_spec.rb:302-342` assert normalization, display, textarea prefill, `422`, and `[]`. |
| C14 (`Esperado` in `aviso`, never `margem`, 1-click `+` attach) | Met | `requests/auxiliary_statements_spec.rb:352` + `system/auxiliary_statements_spec.rb:24` verify `[open]`, `text-aviso`, not `text-margem`/`is-block`, hidden inputs, and real Stimulus submit. |
| C15 (`Esperado` -> `Anexado` -> `Esperado` without duplicates) | Met with edge bug #1 | `requests/auxiliary_statements_spec.rb:376-394` + `system/auxiliary_statements_spec.rb:46-64` prove the normal cycle; fails on bank account rename (Finding #1). |
| C16 (unattached `Esperado` never blocks close; omitted on closed month) | Met | `requests/auxiliary_statements_spec.rb:396` + `auxiliary_statement_spec.rb:312` assert close succeeds and closed month hides unattached `Esperado`. |
| C17 (desktop `1280x900` & mobile `390x844`, Livro-caixa style, zero horizontal overflow) | Met with edge #3 / browser note | `system/auxiliary_statements_spec.rb` passes overflow checks in Cuprite at both viewports; unbroken 100-char label wrapping and live interactive screenshot review noted above. |
