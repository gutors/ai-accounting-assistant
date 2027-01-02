# Request

User messages in session:

- "Vamos com o bloco 1."
- "Sim fechamos nesse formato, siga"
- Answers to product questions for #201:
  - Campo separado vs. reutilizar `observation`: "(Recommended) Campo separado (Legenda de contexto / context_caption), preservado à parte da Observação formal do coordenador"
  - Edição após envio: "(Recommended) Editável enquanto o documento estiver editável pelo operador; quando vier de canal externo futuro (WhatsApp), preservada como legenda de origem (somente leitura)"
  - Fluxo do submitter: "(Recommended) Manter o fluxo atual de cada papel (avulso com legenda para submitter; lote com legenda de grupo + por item para coordenador)"

## Issue #201 — Legenda de contexto no envio de documentos de suporte

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)

```markdown
## Problema

Na prática do fechamento mensal, quem envia uma foto ou PDF costuma mandar junto uma frase curta explicando a despesa (ex.: *"Pgto Cesar 3 notas"*, *"Notas leo cartório"*, *"Sinal pagamento César compra regulador voltagem 27/08"*). Essa legenda é decisiva tanto para o coordenador entender o contexto semanas depois quanto para a IA agrupar reembolsos N:1 e explicar diferenças de valor, mas hoje o envio de documentos não destaca nem preserva facilmente esse contexto junto ao arquivo.

## O que muda

Permitir informar uma **legenda de contexto** curta junto ao envio de um documento de suporte (ou aplicada a um grupo de arquivos enviados juntos), exibindo-a na conferência do documento e enviando-a como sinal de contexto para a análise assistida por IA.

## Critérios de aceitação

- [ ] No envio avulso e no envio em lote (tanto pelo coordenador quanto pelo submitter), é possível informar uma legenda curta opcional associada ao(s) arquivo(s).
- [ ] A legenda fica visível no detalhe do documento de suporte e na revisão de sugestões/casamentos, sem sobrescrever valor, data ou favorecido vindos de XML autorizado ou consulta SEFAZ.
- [ ] Quando documentos entram via canais futuros (como WhatsApp), a legenda original da mensagem é preservada automaticamente nesse mesmo campo.
- [ ] A camada de análise com IA (#197 e tela de revisão) consome a legenda como contexto para sugerir agrupamentos N:1 e rascunhar observações.

**Questões em aberto:** se reutilizamos o campo `observation` já existente em `SupportingDocument` ou se separamos `legenda de envio` (imutável/origem) da `observação` editável do coordenador.

## Fora de escopo

- Alterar regras de obrigatoriedade de `Observação` no casamento (`Match`) quando a soma dos documentos é menor que o pagamento.
```
