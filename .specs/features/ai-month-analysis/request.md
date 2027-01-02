# Request — Monthly AI analysis: Pix proof triage and 3-block review (#200)

User request: "Sim" (continuing Bloco 2 after #197)

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)
Bloco 2 scope confirmed by user: `#195` (done) + `#197` (done) + `#200` (análise do mês em 3 blocos), on branch `feat/v2-bloco-2` with one `plan.md` + independent review per issue.

## Issue #200 — Análise do mês com IA: triagem de comprovantes de Pix e revisão em 3 blocos

### Problema
Mesmo com leitura individual de documentos (#195) e sugestões residuais (#197), o coordenador ainda precisa separar manualmente comprovantes bancários/Pix que não valem como documento fiscal (e que chegam misturados nos lotes de arquivos), além de conferir todos os pagamentos um por um na lista completa do mês. Em um fechamento real, quase metade das imagens enviadas são comprovantes de Pix, enquanto apenas alguns casos pontuais (como um sinal pago por fora ou pequenas taxas de cartório) precisam ser incluídos com observação.

### O que muda
Adicionar uma ação sob demanda **"Analisar mês com IA"** (opcional, convivendo integralmente com o processo manual atual) que analisa em lote os documentos e pagamentos pendentes do mês e apresenta uma **tela de revisão em 3 blocos**:
1. **Prontos para confirmar** — casamentos e exceções com alta confiança (valor, data e contexto coerentes), confirmáveis em lote ou individualmente.
2. **Precisam de atenção / decisão** — divergências de valor com explicação sugerida (ex.: sinal pago por fora), favorecido no banco diferente do emitente do documento, ou comprovantes de Pix/transferência que fecham um valor mas exigem decisão do coordenador.
3. **Faltando documento** — lista objetiva dos pagamentos que continuam sem cobertura, indicando o que buscar/cobrar.

Na triagem do lote, comprovantes bancários/Pix sem valor fiscal ficam sinalizados/separados como ruído provável, podendo ser descartados ou resgatados pelo coordenador quando necessário.

### Critérios de aceitação
- O coordenador pode continuar fazendo todo o fechamento manualmente sem nunca acionar a análise por IA.
- Ao acionar **"Analisar mês com IA"** em um mês aberto com extratos importados, a análise roda em segundo plano (Active Job / Solid Queue) com indicação clara de progresso e não confirma nenhum casamento nem marca nenhuma exceção automaticamente.
- A tela de revisão agrupa os resultados nos 3 blocos (**Prontos para confirmar**, **Precisam de atenção**, **Faltando documento**), exibindo motivo curto e rascunho editável de `Observação` quando aplicável.
- O coordenador consegue confirmar em lote (ou um a um) os itens do bloco **Prontos para confirmar** e decidir individualmente os itens de **Precisam de atenção**.
- Comprovantes de transferência/Pix identificados na triagem de lote ficam separados dos documentos fiscais/recibos, mas podem ser incluídos manualmente em um casamento caso o coordenador decida usá-los.
- Se o provedor de IA falhar ou estiver indisponível, o fluxo manual e o motor determinístico continuam operando sem bloqueio.

### Fora de escopo
- Confirmação automática de casamentos, marcação automática de exceções ou fechamento automático do mês sem ação explícita do coordenador.

## Decisions settled with user before plan
- Dedicated route: `GET /months/:year_month/analysis` accessible from a button (`"Analisar mês com IA"` / `"Ver análise do mês"`) on `/months/:year_month`, keeping `/months/:year_month` and `/months/:year_month/matches` intact for the manual flow.
- Pix proof triage: persisted `triage_status` (`"document"` | `"pix_proof"`) on `SupportingDocument`, separating Pix/transfer proofs into their own triage section with `"Resgatar para documentos"` and `"Descartar"` actions while still allowing manual inclusion in a match.
- Block split: **Prontos para confirmar** = strong deterministic matches/exceptions + high-confidence assisted suggestions without value divergence (`sum(docs) >= sum(payments)`) and without Pix proof (confirmable in batch or 1-by-1); **Precisam de atenção** = medium/low-confidence assisted suggestions, any lesser-sum divergence (with editable `Observação` draft), or any proposal involving a Pix proof (decided 1-by-1 only); **Faltando documento** = remaining pending payments with an objective hint of what to collect.
- Background progress: persisted `MonthAnalysis` record (`queued` / `running` / `completed` / `failed`) executed by `MonthAnalysisJob` (Active Job / Solid Queue) with lightweight 2-second Stimulus polling on `/months/:year_month/analysis` while `queued`/`running`.
