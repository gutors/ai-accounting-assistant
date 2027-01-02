# BB Rende Facil redemptions

**Approved**: 2027-01-01 - user: "Aprovo tudo"
**Settled mid-build:** none
**Review:** sent at c2818c0
**Fix pass:** done - tightened specs for N1-N5 (debit match?/movement?, credit? on 001 ordinary/yield credits, accent-only credit strings, remaining row value 63, case-insensitive ILIKE)

## Problem

`InvestmentTransferCatalog` only filters automatic application **debits** (`BB Rende Fácil`) on Banco do Brasil (`001`) statement imports, while automatic redemption **credits** (`798 — BB Rende Fácil`) are persisted as `Inflow`, shown in `Recebimentos` on `/months/:year_month`, counted in the import toast, and summed into `Receita total` in `SummarySpreadsheet`. Every time the checking account balance is automatically replenished to cover payments, the redeemed amount inflates revenue and the monthly result. Evidence: `app/models/investment_transfer_catalog.rb` (`return false if movement.credit`), `app/models/bank_statement.rb` (`if movement.credit` runs before the catalog check), `spec/fixtures/files/extrato-maio-2026.csv` (5 `798,BB Rende Fácil,C` rows), and issue #198 (August/2026 real close inflated `Receita total` by R$ 2.978,91).

When this ships, Banco do Brasil `BB Rende Fácil` redemption credits are excluded from `Inflow`, `Recebimentos`, import counts, and `Receita total` on new imports and already-imported months alike, while ordinary credits and other banks remain untouched.

## Shape

Reuses `InvestmentTransferCatalog`, `BankStatement#persist_import`, `Inflow`, `SummarySpreadsheet`, `ApplicationController#load_month_page`, and `ActionToast`, mirroring `Payment.without_catalog`. All catalog matching and filtering rules run in Ruby models reached directly by RSpec model and request specs, never in ERB views.

1. Coordinator uploads BB CSV/XLSX -> `BankStatementsController` (exists) -> `BankStatement` (exists) `persist_import`
2. `BankStatement` (exists) `persist_import` checks `InvestmentTransferCatalog` (exists) `movement?` before branching on `movement.credit`, skipping both catalog debits and catalog credits so neither `Payment` nor `Inflow` is inserted
3. `ActionToast` (exists) counts persisted `bank_statement.inflows` and `bank_statement.payments` on the newly imported statement
4. Coordinator opens `/months/:year_month` or exports the workbook -> `ApplicationController` (exists) `load_month_page` and `SummarySpreadsheet` (exists) `inflows` pass queried inflows through `Inflow` (exists) `without_catalog`, calling `InvestmentTransferCatalog` (exists) `inflow?` so leftover pre-fix BB Rende Fácil inflows are omitted without re-upload

```mermaid
sequenceDiagram
    participant C as BankStatementsController
    participant BS as BankStatement
    participant Cat as InvestmentTransferCatalog
    participant AT as ActionToast
    participant AC as ApplicationController
    participant SS as SummarySpreadsheet
    participant I as Inflow
    C->>BS: 1. Upload BB CSV/XLSX -> persist_import
    BS->>Cat: 2. movement? before movement.credit (skip debit and credit)
    BS->>AT: 3. Count persisted inflows and payments
    AC->>I: 4. load_month_page -> without_catalog (calls Cat.inflow?)
    SS->>I: 4. inflows -> without_catalog (calls Cat.inflow?)
    I-->>AC: 4. Filtered inflows without BB Rende Facil
    I-->>SS: 4. Filtered inflows without BB Rende Facil
```

**Changes underneath**

| Front | What changes |
| --- | --- |
| domain | `InvestmentTransferCatalog` previously matched COMPE `001` `rende facil` debits only (`.specs/features/month-overview-lists/plan.md` AC 13 treated BB `Rende Fácil` credits as `Inflow`). Now COMPE `001` `rende facil` credits (automatic redemptions) are also excluded from `Inflow` and `Receita total`. Ordinary credits and non-`001` banks remain `Inflow`. Callers branching on it today: `BankStatement#persist_import`, `InvestmentTransferCatalog`, `SummarySpreadsheet#inflows`, `ApplicationController#load_month_page` |
| stored data | nothing to migrate; leftover `Inflow` rows matching the catalog on COMPE `001` are hidden on read via `Inflow.without_catalog` (exact mirror of `Payment.without_catalog`); new imports do not insert them |
| readers | `GET /months/:year_month` (`Recebimentos` list), `SummarySpreadsheet` (`Recebimentos` rows and `Receita total` formula), `ActionToast` import movement counts, existing specs using `extrato-maio-2026.csv`/`.xlsx` (inflow count changes from `18` to `13` because the fixture has 5 `798,BB Rende Fácil,C` rows) |

```mermaid
erDiagram
    Organization ||--o{ Month : "closes"
    Organization ||--o{ BankAccount : "has"
    Bank ||--o{ BankAccount : "catalog"
    Month ||--o{ BankStatement : "has"
    BankAccount ||--o{ BankStatement : "statement for"
    BankStatement ||--o{ Inflow : "credits"
    BankStatement ||--o{ Payment : "debits"
```

New: nothing - the catalog stays in code, not a table.

## Surface

None - nothing consumed outside

(No route is added and no HTTP contract or authorization rule changes; existing `POST /months/:year_month/bank_statements` and `GET /months/:year_month` keep their routes, inputs, statuses, and access rules.)

## Landing

| One-way door | Literal shape | Alternative rejected |
| --- | --- | --- |
| In-code catalog extended to both directions (debit and credit) | `InvestmentTransferCatalog::ROWS` keeps `{ compe: "001", substring: "rende facil" }` matched against `I18n.transliterate(history.to_s).downcase`; `movement?` checks catalog before `movement.credit`; `Inflow.without_catalog` mirrors `Payment.without_catalog` so pre-existing rows disappear on read without DB backfill | Data migration deleting historical `Inflow` rows (irreversible if a closed month needs historical audit) and separate credit-only catalog or DB table (unnecessary divergence from `Payment.without_catalog`) |

- Nothing else in this change is hard to reverse

## Criteria

### S1: BB Rende Facil redemptions are excluded on import and in readers (P1)

Banco do Brasil `BB Rende Fácil` credits (automatic redemptions) and debits (automatic applications) are excluded from `Inflow`, `Payment`, `Recebimentos`, import counts, and `Receita total` on new imports and on read of already-imported months.

**Acceptance Criteria**

1. WHEN `InvestmentTransferCatalog` evaluates a credit or debit on COMPE `001` whose history contains `Rende Fácil`, `RENDE FACIL`, or `rende facil` THEN `match?`, `credit?`, `debit?`, and `movement?` SHALL return `true`
   - `001` + `BB Rende Fácil — Rende Facil` (credit) → `true`; `001` + `RENDE FACIL` (credit) → `true`; `001` + `Transferência — BB Rende Fácil` (debit) → `true`
2. WHEN `InvestmentTransferCatalog` evaluates a credit or debit on a bank other than COMPE `001` (such as COMPE `033`) containing `Rende Fácil`, or an ordinary credit on COMPE `001` (such as `Pix - Recebido`, `TED-Crédito em Conta`, or `Transferência recebida`) THEN `match?` and `movement?` SHALL return `false`
   - `033` + `Transferência — BB Rende Fácil` (credit) → `false`; `033` + `Transferência — BB Rende Fácil` (debit) → `false`; `001` + `Pix - Recebido — 04/05 17:51 DIEGO` (credit) → `false`
3. WHEN `BankStatement.import` imports the BB May 2026 fixture (`extrato-maio-2026.xlsx` or `extrato-maio-2026.csv`) on COMPE `001` THEN the system SHALL persist `13` `Inflow` records (omitting all 5 `798 — BB Rende Fácil` credits) and `8` `Payment` records (omitting all `351 — BB Rende Fácil` debits), and no `Inflow` or `Payment` history SHALL contain `Rende`
4. WHEN `BankStatement#persist_import` runs on COMPE `001` with an ordinary credit, a `BB Rende Fácil` credit, a `BB Rende Fácil` debit, and an ordinary debit THEN the system SHALL persist `1` `Inflow` (the ordinary credit) and `1` `Payment` (the ordinary debit), and the import success toast SHALL read `Extrato de Conta Principal importado: 1 recebimento e 1 pagamento.` (and for `extrato-maio-2026.xlsx`, `Extrato de Conta Principal importado: 13 recebimentos e 8 pagamentos.`)
5. WHEN `BankStatement#persist_import` runs on COMPE `033` with a credit whose history is `Transferência — BB Rende Fácil` THEN the system SHALL insert it as `1` `Inflow` (and a matching debit as `1` `Payment`)
6. WHEN `Inflow.without_catalog` filters persisted `Inflow` records THEN it SHALL omit COMPE `001` rows matching `rende facil` (case- and accent-insensitive) and SHALL keep ordinary COMPE `001` inflows and COMPE `033` inflows containing `Rende Fácil`
7. WHILE a leftover COMPE `001` `Inflow` row with history `BB Rende Fácil — Rende Facil` exists in the database alongside an ordinary `Inflow`, WHEN `SummarySpreadsheet` builds for that month THEN the `Recebimentos` section SHALL include the ordinary inflow and SHALL omit the `BB Rende Fácil` row so it is excluded from the `Receita total` SUM range
8. WHILE a leftover COMPE `001` `Inflow` row with history `BB Rende Fácil — Rende Facil` exists in the database alongside an ordinary `Inflow`, WHEN a coordinator GETs `/months/2026-05` after accounts are confirmed THEN `Recebimentos` SHALL list the ordinary inflow and SHALL omit the `BB Rende Fácil` row

## Out of scope

| Excluded | Why |
| --- | --- |
| Net yield / IR / IOF accounting from the BB Rende Fácil PDF | Handled as an auxiliary statement PDF in #199, not checking-account inflows |
| Catalog entries for banks other than Banco do Brasil (`001`) | Out of #198 scope; future banks add rows to `InvestmentTransferCatalog::ROWS` |
| Database migration deleting already-persisted `Inflow` rows | Read-time filtering via `Inflow.without_catalog` hides them non-destructively (same pattern as `Payment.without_catalog`) |

## Assumptions

| Assumption | Chosen default | Rationale | Confirmed? |
| --- | --- | --- | --- |
| Leftover pre-fix BB Rende Fácil inflows | Filter them on read via `Inflow.without_catalog` in `SummarySpreadsheet#inflows` and `ApplicationController#load_month_page`, mirroring `Payment.without_catalog` | Fixes existing open months immediately without requiring statement re-upload or destructive migration | y |
| Catalog match rule for BB redemptions | Reuse `{ compe: "001", substring: "rende facil" }` on transliterated lowercase `history` for both debits (`351`) and credits (`798`) | Covers `BB Rende Fácil` applications and redemptions in BB CSV/XLSX while keeping ordinary credits (`Pix`, `TED`, `Transferência recebida`) intact | y |

**Open questions:** none - all resolved or logged above.

## Differences from the source

None - the product matches the source

## Sources

- GitHub issue #198 ("BB Rende Fácil: excluir resgates da receita total na importação do extrato") - binding - bug description, acceptance criteria, and out-of-scope boundaries
- GitHub issue #205 ("v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares") - binding - v2 parent umbrella
- `.specs/features/month-overview-lists/plan.md` - binding - prior `InvestmentTransferCatalog` and `without_catalog` pattern (AC 13 superseded by #198)
