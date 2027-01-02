# Request — AI residual match and exception suggestions (#197)

User request: "Sim vamos" (continuing Bloco 2 after #195)

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)
Bloco 2 scope confirmed by user: `#195` (done) + `#197` (sugestões residuais) + `#200` (análise do mês em 3 blocos), on branch `feat/v2-bloco-2` with one `plan.md` + independent review per issue.

## Issue #197 — Sugestões assistidas por IA para casamentos residuais e exceções documentais

### Problema
O motor atual de sugestões só encontra casamentos por valor exato (1:1 ou 2 pagamentos para 1 documento) com comparação literal de texto no favorecido, sem considerar proximidade de data nem 1 pagamento cobrindo múltiplos documentos soltos. Já as sugestões de exceção só cobrem honorário do contador por chave PIX ou CPF/CNPJ literal, deixando tarifas bancárias e tipos extras de exceção da organização para marcação manual todo mês.

### O que muda
Adicionar uma segunda camada assistida por IA que atua apenas sobre os pagamentos e documentos de suporte que o motor determinístico não resolveu com alta confiança — propondo casamentos residuais (incluindo razão social vs. nome fantasia, proximidade de data e grupos 1 pagamento para N documentos) e sugestões de exceção documental (tarifa bancária, honorário do contador e tipos extras ativos da organização), sempre sujeitas à confirmação explícita do coordenador.

### Critérios de aceitação
- O motor determinístico atual continua rodando primeiro; a camada assistida atua apenas sobre pagamentos pendentes e documentos de suporte ainda sem sugestão forte.
- Sugestões de casamento podem relacionar razão social do documento com nome fantasia ou abreviação no histórico do extrato, considerar proximidade de data e propor agrupamentos válidos (1 pagamento para N documentos ou N pagamentos para 1 documento).
- Quando a soma dos documentos sugeridos for menor que o pagamento, a sugestão pode rascunhar uma observação inicial editável, mantendo a obrigatoriedade de revisão e confirmação do coordenador.
- Sugestões de exceção passam a cobrir tarifa bancária (quando ativa), honorário do contador (quando ativo) e tipos extras de exceção ativos da organização, usando o nome e a justificativa cadastrada.
- Nenhuma sugestão da IA confirma casamento nem marca exceção automaticamente; pagamentos continuam como documento faltante até a confirmação explícita do coordenador.
- Cada sugestão assistida exibe um motivo curto e objetivo na interface para agilizar a conferência, sem apresentar o produto como "assistente de IA".
- Se o provedor de IA falhar ou estiver indisponível, o mês continua operando normalmente apenas com o motor determinístico.

### Fora de escopo
- Confirmação automática de casamentos, marcação automática de exceções ou fechar para envio sem ação do coordenador.
- Preenchimento automático da coluna "Detalhes" na planilha-resumo (fica condicionado à validação com contadores nos pilotos).

## Decisions settled with user before plan
- Trigger: on-demand discreet button (`"Buscar sugestões"`) in `Casar pagamentos`, persisting residual suggestions for the month so reloads make zero AI calls.
- Strong deterministic boundary: only exact-amount matches (`:equal` 1:1 and `:format_2` 2:1) plus deterministic `accountant_fee` exception count as strong; payments without an exact match (or with only weak `:greater`/`:lesser` guesses) and remaining unmatched documents go to the assisted layer.
- Exception suggestion UI: display the suggested exception kind + short objective reason with a quick-fill button (`"Preencher exceção"`) to populate the form so the coordinator reviews and explicitly clicks `"Marcar exceção"`.
- Historical months: deferred to `#202`; `#197` uses pending payments of the month, unmatched documents (including `context_caption`), accountant info, and active exception offers (`bank_fee`, `accountant_fee`, active `ExtraExceptionKind`s with name & justification).
- Provider config: reuse OpenAI-compatible HTTP config (`AI_API_KEY` falling back to `AI_VISION_API_KEY`, `AI_BASE_URL` falling back to `AI_VISION_BASE_URL`, optional `AI_SUGGESTION_MODEL` falling back to `AI_VISION_MODEL`, optional `AI_SUGGESTION_TIMEOUT_SECONDS` falling back to `AI_VISION_TIMEOUT_SECONDS`).
