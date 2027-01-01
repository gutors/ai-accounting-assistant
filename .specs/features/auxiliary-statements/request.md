# Request

User messages in session:

- "Vamos com o bloco 1."
- "Sim fechamos nesse formato, siga"
- Answers to product questions:
  - Vínculo com conta bancária: "(Recommended) Vínculo opcional com conta bancária (pode vincular a uma conta ou deixar geral do mês)"
  - Configuração em `/setup`: "(Recommended) Sim, já permitir configurar o(s) extrato(s) auxiliar(es) esperado(s) na conta em /setup (já pré-sugere no mês sem digitar e prepara a #204, sem nunca bloquear o fechamento)"
  - Visibilidade na tela do mês: "(Recommended) Sempre visíveis perto de Contas bancárias, tanto antes quanto depois de Iniciar fechamento (e em leitura no mês fechado)"
- Prototype choice and `/setup` list decision:
  - "opcao 3.\numa lista de extartos auxiliares"
  - Chosen option from `.impeccable/mocks/auxiliary-statements.html`: Option 3 (collapsible `Extratos auxiliares` block right below `Contas bancárias`, collapsed when empty and automatically open when any expected or attached auxiliary statement exists) plus a list of expected auxiliary statements per bank account in `/setup`.

## Issue #199 — Extratos auxiliares no fechamento e no pacote mensal (ex.: BB Rende Fácil)

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)

```markdown
## Problema

Algumas contas bancárias exigem o envio ao contador de extratos complementares além do extrato da conta corrente — como o **extrato mensal do BB Rende Fácil** (aplicação automática vinculada à conta do Banco do Brasil). Hoje o fechamento só aceita um PDF e uma planilha por conta bancária cadastrada, obrigando o coordenador a lembrar de anexar o extrato auxiliar manualmente fora do sistema antes de entregar o pacote mensal.

## O que muda

Permitir anexar **extratos auxiliares** (PDF) ao mês aberto — vinculados a uma conta bancária ou ao mês — para que sejam incluídos automaticamente na pasta `extratos/` do pacote mensal ao fechar para envio, sem gerar movimentações duplicadas de entradas ou pagamentos.

## Critérios de aceitação

- [ ] Na visão do mês aberto, o coordenador consegue anexar, visualizar, substituir ou remover um ou mais extratos auxiliares em PDF (com nome/rótulo descritivo, ex.: `BB Rende Fácil`).
- [ ] Extratos auxiliares não exigem planilha CSV/XLSX e não geram linhas em `Recebimentos` nem em `Custos/Despesas`.
- [ ] Ao fechar para envio, cada extrato auxiliar é gravado na pasta `extratos/` do pacote mensal com nome slugificado e legível (ex.: `extratos/extrato-banco-do-brasil-rende-facil.pdf`).
- [ ] O extrato auxiliar fica preservado no mês fechado e é restaurado junto com os demais arquivos caso a pasta do mês no Drive precise ser restaurada.

**Questões em aberto:** se a organização pode marcar na configuração da conta bancária que ela costuma ter um extrato auxiliar esperado todo mês (para o alerta na revisão pré-envio).

## Fora de escopo

- Parsing automático de rendimentos, IR ou IOF dentro do PDF do Rende Fácil.
```
