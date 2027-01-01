# Request

User messages in session:

- "Vamos com o bloco 1." (in response to the proposed Bloco 1 sequence starting with issue #198)

## Issue #198 — BB Rende Fácil: excluir resgates da receita total na importação do extrato

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)

```markdown
## Problema

Atualmente o `InvestmentTransferCatalog` filtra apenas os **débitos** de aplicação automática (`BB Rende Fácil`) na importação do extrato do Banco do Brasil, mas mantém os **créditos de resgate** (código histórico `798 — BB Rende Fácil`) como recebimentos (`Inflow`). Na prática, toda vez que o saldo da conta corrente é recomposto automaticamente para cobrir pagamentos, o valor resgatado entra somado na `Receita total` da planilha-resumo — inflando artificialmente a receita e o resultado do mês (ex.: no teste real de agosto/2026, R$ 2.978,91 em resgates foram somados como receita).

## O que muda

Reconhecer também os créditos de resgate do catálogo de transferências de aplicação (`InvestmentTransferCatalog`) para que não sejam gravados como `Inflow` nem somados na `Receita total` da planilha-resumo.

## Critérios de aceitação

- [ ] Na importação de extrato do Banco do Brasil (`001`), lançamentos de crédito `BB Rende Fácil` (resgate automático) não criam `Inflow` e não entram na `Receita total` da planilha-resumo.
- [ ] Débitos `BB Rende Fácil` continuam filtrados e não criam `Payment`.
- [ ] Outros créditos do extrato (Pix recebido, TED, transferências, rendimentos reais de conta) continuam sendo importados normalmente como `Inflow`.
- [ ] Testes de unidade e importação cobrem tanto aplicação (débito) quanto resgate (crédito) do catálogo.

## Fora de escopo

- Contabilização de rendimento líquido de aplicação financeira a partir do PDF do Rende Fácil (o PDF segue como extrato auxiliar no pacote mensal).
```
