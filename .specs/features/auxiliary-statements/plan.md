# Auxiliary statements

**Approved**: 2027-01-01 - user: "aprovo"
**Settled mid-build:** none
**Review:** sent at 024bc0f
**Fix pass:** done - fixed account-rename slot dedup (#1), duplicate DOM ids (#2), long-label mobile wrapping (#3), and secondary specs (#5); kept #4 preview format per C2

## Problem

Some bank accounts require sending complementary monthly statements to the accountant in addition to the checking-account statement — such as the **BB Rende Fácil** automatic-sweep PDF linked to a Banco do Brasil account. Today the close flow only accepts one PDF and one spreadsheet per registered `BankAccount` (`BankStatement` has a unique `[month_id, bank_account_id]` index and requires a CSV/XLSX spreadsheet), forcing the coordinator to remember and attach complementary PDFs manually outside the app before delivering the monthly package. Evidence: `app/models/bank_statement.rb` (`MISSING_SPREADSHEET`, unique index per account/month), `app/models/month_package.rb` (`statement_files` reads only `bank_statements`), and issue #199.

When this ships, a coordinator can configure a list of expected auxiliary statements per bank account in `/setup`, attach/view/replace/remove one or more auxiliary PDFs on an open month (linked to an account or general to the month) without spreadsheets or duplicate bank movements, and have every auxiliary PDF written to `extratos/` at close-for-send and restored with the closed month.

## Shape

Reuses `Month`, `BankAccount`, `BankAccountsController`, `MonthPackage`, `SummarySpreadsheet`, `ActionToast`, `ApplicationController#load_month_page`, `ApplicationController#load_setup`, Active Storage Disk, and the Livro-caixa ruled sheets in `months/show` and `setup/_banks`. All validation, slugging, expected-list normalization, expected-vs-attached slot resolution, package path collision handling, and organization scoping run in Ruby models and controllers covered by RSpec model, request, and system specs, never in ERB views.

1. Coordinator creates or edits a bank account in `/setup` with a list of expected auxiliary statement labels -> `BankAccountsController` (exists) -> `BankAccount` (exists) normalizes, deduplicates, and persists `expected_auxiliary_statements` (door 1)
2. Coordinator opens `GET /months/:year_month` -> `MonthsController` (exists) -> `ApplicationController` (exists) `load_month_page` calls `AuxiliaryStatement` (door 2) `slots_for` to merge persisted auxiliary PDFs with unattached expected labels from active bank accounts (open months only; closed months return persisted PDFs only)
3. `months/show` (exists) renders the collapsible Extratos auxiliares fold (door 3) right below `Contas bancárias` — collapsed when there are no expected or attached slots and no error, open automatically when at least one slot exists
4. Coordinator attaches, replaces, or removes an auxiliary PDF via `POST`, `PATCH`, or `DELETE /months/:year_month/auxiliary_statements` -> `AuxiliaryStatementsController` (new) -> `AuxiliaryStatement` (door 2) enforces open month, PDF-only/10 MB limit, non-blank label (<= 100 chars), org-scoped optional `bank_account_id`, and unique `package_slug` per month, returning `302` with `ActionToast` (exists) or `422` on `months/show`
5. Coordinator clicks an attached filename -> Active Storage serves the attached PDF in both open and closed months
6. Coordinator triggers `POST /months/:year_month/close` or `POST /months/:year_month/restore` -> `Month` (exists) -> `MonthPackage` (exists) includes every attached auxiliary PDF under `extratos/extrato-<package_slug>.pdf` without creating `Inflow`/`Payment` rows or blocking close when expected slots are unattached
7. Coordinator discards a never-sent open month via `DELETE /months/:year_month` -> `Month` (exists) `discard_never_sent` destroys its `auxiliary_statements` alongside `bank_statements`

```mermaid
sequenceDiagram
    participant C as Coordinator
    participant BAC as BankAccountsController
    participant BA as BankAccount
    participant MC as MonthsController
    participant AC as ApplicationController
    participant ASC as AuxiliaryStatementsController
    participant AS as AuxiliaryStatement
    participant AT as ActionToast
    participant M as Month
    participant MP as MonthPackage
    participant V as months/show
    C->>BAC: 1. POST/PATCH /bank_accounts with expected list
    BAC->>BA: 1. normalize and persist expected_auxiliary_statements
    C->>MC: 2. GET /months/:year_month
    MC->>AC: 2. load_month_page
    AC->>AS: 2. slots_for(month, active_bank_accounts)
    AS-->>V: 3. render #month-auxiliary-statements.aux-fold
    C->>ASC: 4. POST/PATCH/DELETE auxiliary_statements
    ASC->>AS: 4. validate PDF, label, slug, open month, org scope
    ASC->>AT: 4. build success toast or render 422 on months/show
    C->>M: 6. POST close / restore
    M->>MP: 6. include extratos/extrato-<package_slug>.pdf
    C->>M: 7. DELETE never-sent month -> destroy auxiliary_statements
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | Introduces **Auxiliary statement** (complementary PDF on a `Month`, optionally linked to an organization `BankAccount` or general to the month, packaged in `extratos/`, creating zero `Inflow`/`Payment` rows and never blocking `close-for-send`). Adds optional `expected_auxiliary_statements` list to `BankAccount` (pre-listed as non-blocking `Esperado` in `aviso` on open months and ready for #204 pre-send checks). `BankStatement`, `Inflow`, `Payment`, and `SummarySpreadsheet` semantics are unchanged |
| stored data | New table `auxiliary_statements` (door 2) and new `expected_auxiliary_statements` string array column on `bank_accounts` with default `[]` (door 1); no backfill for existing rows |
| readers | `GET /months/:year_month` (renders `details#month-auxiliary-statements.aux-fold` below `Contas bancárias`; existing `details.month-fold` selectors stay untouched), `GET /setup` (`_banks` shows expected auxiliary labels in meta and multi-line field in form), `MonthPackage` (`close` and `restore`), `Month#discard_never_sent`, `ActionToast` |

```mermaid
erDiagram
    Organization ||--o{ BankAccount : "has"
    Organization ||--o{ Month : "closes"
    Month ||--o{ BankStatement : "has"
    BankAccount ||--o{ BankStatement : "statement for"
    Month ||--o{ AuxiliaryStatement : "includes"
    BankAccount |o--o{ AuxiliaryStatement : "optionally links"
```

New: `AuxiliaryStatement` entity (belongs to `Month`, optional `BankAccount`, `has_one_attached :pdf`) and `BankAccount#expected_auxiliary_statements` list. One-way constraints: unique `[month_id, package_slug]` on `auxiliary_statements` (door 2); `expected_auxiliary_statements` `string[]` NOT NULL default `[]` on `bank_accounts` (door 1).

## Surface

| Route | In | Out | Status | Who |
| --- | --- | --- | --- | --- |
| `POST /bank_accounts` | existing fields + optional `expected_auxiliary_statements` (newline-delimited text or array) | redirect to `/setup?item=banks` or `setup/show` | `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter `404` |
| `PATCH /bank_accounts/:id` | existing fields + optional `expected_auxiliary_statements` | redirect to `/setup?item=banks` or `setup/show` | `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter or other-org `404` |
| `POST /months/:year_month/auxiliary_statements` | `label`, optional `bank_account_id`, `pdf` | redirect to `/months/:year_month` with toast, or `months/show` with notice | `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter or other-org month/account `404` |
| `PATCH /months/:year_month/auxiliary_statements/:id` | optional `pdf`, optional `label`, optional `bank_account_id` | redirect to `/months/:year_month` with toast, or `months/show` with notice | `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter or other-org `404` |
| `DELETE /months/:year_month/auxiliary_statements/:id` | none | redirect to `/months/:year_month` with toast, or `months/show` with notice | `302`, `422`, `302` `/login`, `404` | focused coordinator; unsigned `302` `/login`; submitter or other-org `404` |

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| `bank_accounts.expected_auxiliary_statements` column | `t.string :expected_auxiliary_statements, array: true, default: [], null: false`; normalized on save by splitting on newlines, stripping whitespace, dropping blanks, deduplicating case-insensitively while preserving order, max 100 chars per item | Separate `expected_auxiliary_statements` join table (unnecessary CRUD lifecycle and joins for short labels per account); single scalar string column (user explicitly requested a list) |
| `auxiliary_statements` table and Drive filename slug | Table `auxiliary_statements(month_id NOT NULL FK, bank_account_id NULL FK, label VARCHAR(100) NOT NULL, slug VARCHAR NOT NULL, package_slug VARCHAR NOT NULL, timestamps)` with `unique index [:month_id, :package_slug]` and Active Storage `has_one_attached :pdf` (`.pdf` only, max 10 MB). `package_slug`: when `bank_account` is present and `!slug.start_with?("#{bank_account.slug}-")`, `"#{bank_account.slug}-#{slug}"`; otherwise `slug`. `MonthPackage` writes `extratos/extrato-#{package_slug}.pdf` (if that exact path is already taken by a main `BankStatement`, writes `extratos/extrato-#{package_slug}-aux-#{id}.pdf` so a main statement is never overwritten) | Overloading `bank_statements` with nullable `spreadsheet` (breaks `Presente`, `missing_active_statement?`, unique `[month_id, bank_account_id]`, and `confirm_accounts` invariants) |
| Dedicated `.aux-fold` disclosure class on `months/show` | `<details id="month-auxiliary-statements" class="aux-fold">` sharing the `.month-fold` visual styling without the `.month-fold` class name | Reusing `.month-fold` (breaks existing request specs asserting `details.month-fold` is empty before `accounts_confirmed` and lists only the 3 movement sections) |

- Nothing else in this change is hard to reverse

## Criteria

### S1: Attach, view, replace, and remove auxiliary PDFs on an open month (P1)

A coordinator can manage one or more auxiliary PDFs on an open month (linked to an organization bank account or general to the month) via the collapsible `Extratos auxiliares` section right below `Contas bancárias`, with zero bank movements created and read-only viewing on closed months.

**Acceptance Criteria**

1. WHEN a coordinator opens `GET /months/2026-05` with no expected and no attached auxiliary statements (both before and after `Iniciar fechamento`) THEN `details#month-auxiliary-statements.aux-fold` SHALL be present below `Contas bancárias`, SHALL be collapsed (`open` attribute absent), and SHALL show `Extratos auxiliares` with `nenhum ainda`
2. WHEN a coordinator POSTs `/months/2026-05/auxiliary_statements` with `label: "BB Rende Fácil"`, optional `bank_account_id` (an organization bank account or blank for `Geral do mês`), and a valid `.pdf` file (<= 10 MB) THEN the system SHALL persist one `AuxiliaryStatement` with the attached PDF, SHALL create `0` `Inflow` rows and `0` `Payment` rows, SHALL respond `302` to `/months/2026-05` with a success toast naming `BB Rende Fácil`, and the reopened `GET /months/2026-05` SHALL render `details#month-auxiliary-statements[open]` listing `BB Rende Fácil`, its account name (or `Geral do mês`), `Anexado`, a clickable link to view the PDF, and its Drive path preview `extratos/extrato-<package_slug>.pdf`
3. IF a coordinator POSTs `/months/2026-05/auxiliary_statements` with a missing or non-PDF file (CSV, XLSX, or JPEG), a PDF over `10_485_760` bytes, a blank label, a label over 100 characters, a label whose `package_slug` already exists in that month, or while the month is closed THEN the system SHALL respond `422`, SHALL persist no `AuxiliaryStatement`, and SHALL show an error notice on `months/show` (with `details#month-auxiliary-statements[open]`)
   - missing file → `422` `Envie o arquivo PDF`; `.csv` file → `422` `O extrato auxiliar deve ser um arquivo PDF`; 10_485_761 bytes → `422` `Cada arquivo pode ter no máximo 10 MB`; blank label → `422` `Informe o nome do extrato auxiliar`; duplicate `package_slug` in same month → `422`; closed month → `422` `Mês fechado`
4. WHEN a coordinator PATCHes `/months/2026-05/auxiliary_statements/:id` on an open month with a new `.pdf` file (and/or updated `label` / `bank_account_id`) THEN the system SHALL replace the attached PDF (and update `label`/`package_slug` if provided) and respond `302` to `/months/2026-05` with a success toast; IF the month is closed or the file is invalid THEN it SHALL respond `422` and keep the previous PDF intact
5. WHEN a coordinator DELETEs `/months/2026-05/auxiliary_statements/:id` on an open month THEN the system SHALL remove the `AuxiliaryStatement` and purge its PDF and respond `302` to `/months/2026-05` with a success toast; IF the month is closed THEN it SHALL respond `422` (`Mês fechado`) and keep the record intact
6. WHILE a month is closed, WHEN a coordinator GETs `/months/2026-05` THEN persisted auxiliary statements SHALL remain visible with clickable PDF links and SHALL not show attach, replace, or remove controls
7. WHEN an unauthenticated client calls `POST`/`PATCH`/`DELETE /months/2026-05/auxiliary_statements` THEN the system SHALL respond `302` to `/login`; WHEN a submitter calls them OR a coordinator targets another organization's month, bank account, or auxiliary statement THEN the system SHALL respond `404` and persist nothing
8. WHEN a coordinator discards a never-sent open month (`DELETE /months/2026-05`) that has attached auxiliary statements THEN `Month#discard_never_sent` SHALL destroy the auxiliary statements and the month without foreign-key errors
9. WHEN `SummarySpreadsheet` builds for a month with attached auxiliary statements THEN it SHALL include `0` rows from auxiliary statements in `Recebimentos` and `Custos/Despesas`

### S2: Include auxiliary PDFs in monthly package at close-for-send and restore (P1)

Every attached auxiliary PDF is written into `extratos/` at close-for-send with a readable slugified name and restored identically from the closed month.

**Acceptance Criteria**

10. WHEN `MonthPackage.files` builds for a month with an auxiliary statement linked to bank account `Banco do Brasil` (`slug: "banco-do-brasil"`) and label `Rende Fácil` AND an unlinked auxiliary statement with label `Rendimento Poupança` THEN the package tree SHALL contain `extratos/extrato-banco-do-brasil-rende-facil.pdf` and `extratos/extrato-rendimento-poupanca.pdf` with the exact uploaded PDF bytes
    - Account `Banco do Brasil` + label `Banco do Brasil Rende Fácil` → `extratos/extrato-banco-do-brasil-rende-facil.pdf` (no duplicated account prefix); unlinked auxiliary whose slug matches a main `BankStatement` account slug → disambiguated `extratos/extrato-<slug>-aux-<id>.pdf` without overwriting the main statement PDF
11. WHEN a coordinator closes a month (`POST /months/2026-05/close`) with auxiliary statements attached THEN the Drive archive writer SHALL receive those auxiliary PDFs inside `extratos/`, and closing SHALL keep all auxiliary statements preserved on the closed month
12. WHEN a coordinator restores a closed month (`POST /months/2026-05/restore`) THEN the Drive archive writer SHALL receive the exact same auxiliary PDFs inside `extratos/`

### S3: Configure expected auxiliary statements list per bank account in `/setup` and pre-list them on open months (P1)

Coordinators can maintain a list of expected auxiliary statements per bank account in `/setup`; open months automatically pre-list unattached expected items in non-blocking `aviso` style with 1-click PDF attach.

**Acceptance Criteria**

13. WHEN a coordinator creates or updates a bank account via `POST /bank_accounts` or `PATCH /bank_accounts/:id` with `expected_auxiliary_statements` containing multiple lines (including blank lines, surrounding whitespace, and case-insensitive duplicates such as `"  BB Rende Fácil \n\nFundo Reserva\nbb rende fácil"`) THEN `BankAccount` SHALL persist `["BB Rende Fácil", "Fundo Reserva"]`, and `GET /setup?item=banks` SHALL display `Auxiliares esperados: BB Rende Fácil, Fundo Reserva` on that account row and prefill the multi-line textarea when editing
    - Label over 100 characters → `422` and bank account is not saved; empty textarea → persists `[]`
14. WHILE an open month belongs to an organization whose active bank account has `expected_auxiliary_statements: ["BB Rende Fácil"]` and no matching auxiliary PDF is attached yet, WHEN a coordinator GETs `/months/2026-05` THEN `details#month-auxiliary-statements.aux-fold` SHALL render `[open]`, SHALL show `BB Rende Fácil` with account name and status `Esperado` styled in `aviso` (never `margem` red), and SHALL offer a 1-click PDF attach control (`+`) posting to `POST /months/2026-05/auxiliary_statements` with `label` and `bank_account_id`
15. WHEN that coordinator attaches the PDF for `BB Rende Fácil` on that account THEN the `Esperado` row SHALL become `Anexado` (no duplicate row for `BB Rende Fácil`); WHEN the coordinator later removes that PDF while the month is open THEN the row SHALL return to `Esperado`
16. WHILE an active bank account has an unattached expected auxiliary statement AND all required main statements and matches/exceptions are complete, WHEN a coordinator POSTs `/months/2026-05/close` THEN the system SHALL close the month without blocking, and `GET /months/2026-05` on the closed month SHALL omit the unattached `Esperado` slot (displaying only actually attached auxiliary PDFs)
17. WHEN the month page and `/setup?item=banks` are opened on desktop (`1280x900`) and mobile (`390x844`) THEN all auxiliary statement rows, actions, and `/setup` fields SHALL render in the Livro-caixa style with zero horizontal overflow (`scrollWidth <= innerWidth`)

## Out of scope

| Excluded | Why |
| --- | --- |
| Parsing yields, IR, or IOF from BB Rende Fácil or auxiliary PDFs | Explicitly excluded by issue #199 |
| Pre-send review alert modal/checklist when an expected auxiliary statement is missing | Belongs to issue #204 ("Revisão pré-envio"); #199 stores the expected list and shows `Esperado` on the month page |
| Accepting CSV, XLSX, or image files as auxiliary statements | Issue #199 specifies PDF complementary statements only |
| Exposing auxiliary statements to Submitters | Submitters never see bank statements or month close pages (`GLOSSARY.md`) |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Multi-line input for the expected auxiliary list in `/setup` | One label per line in a `<textarea>` (stripped, blanks dropped, case-insensitively deduplicated, max 100 chars per label) | Clean Livro-caixa form control that supports arbitrary lists without fragile comma escaping or extra JS widgets | y |
| Removing an attached PDF for a configured expected label | Deleting the `AuxiliaryStatement` returns the row to `Esperado` on the open month; removing an ad-hoc auxiliary removes the row completely | Keeps `/setup` as the single source of truth for recurring monthly expectations | y |
| Unattached expected slots on a closed month | Omitted from the closed month view (reappear if the month is reopened) | A closed month reflects only the frozen files actually written to the monthly package | y |
| Drive filename prefix deduplication | `extratos/extrato-<account_slug>-<label_slug>.pdf` unless `label_slug` already begins with `<account_slug>-`; `extratos/extrato-<label_slug>.pdf` when `Geral do mês` | Produces `extratos/extrato-banco-do-brasil-rende-facil.pdf` naturally without repeating the bank name | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source (in `/setup`, the prototype's single text input is expanded to a multi-line textarea per the user's choice `"uma lista de extartos auxiliares"`).

## Sources

- GitHub issue #199 ("Extratos auxiliares no fechamento e no pacote mensal (ex.: BB Rende Fácil)") - binding - scope, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
- `.impeccable/mocks/auxiliary-statements.html` (Option 3) - non-binding - user: "opcao 3. uma lista de extartos auxiliares" - informs layout, collapsible fold behavior, `aviso` color for `Esperado`, and `/setup` bank-account list
