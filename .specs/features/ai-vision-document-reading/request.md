# Request — AI vision document reading (#195)

User request: "Vamos iniciar o bloco 2 da v2"

Parent umbrella: #205 (`v2: Fechamento mensal assistido por IA, entrada via WhatsApp e extratos auxiliares`)
Bloco 2 scope confirmed by user: `#195` (leitura de fotos/PDFs) + `#197` (sugestões residuais) + `#200` (análise do mês em 3 blocos), on a single branch `feat/v2-bloco-2` with one `plan.md` + independent review per issue.

## Issue #195 — Leitura assistida por IA de fotos e PDFs de documentos de suporte

### Problema
Hoje a extração de campos de fotos e PDFs de documentos de suporte depende de OCR local (`tesseract`) com regras fixas de texto. Recibos em JPEG/PNG não são lidos, comprovantes de aplicativos são descartados e fotos com iluminação ruim, cupons térmicos apagados ou recibos fora do padrão caem para digitação manual — aumentando o atrito de coordenadores e submitters, especialmente na inclusão em lote.

### O que muda
Usar extração assistida por visão (IA) como fallback quando o documento de suporte não traz XML autorizado nem obtém dados via consulta SEFAZ identificada, preenchendo tipo (`nota fiscal` ou `recibo`), chave de acesso (quando visível), valor, data e favorecido (distinguindo quem recebeu de quem pagou em recibos) para revisão antes de salvar.

### Critérios de aceitação
- Quando um documento de suporte tiver XML autorizado ou consulta SEFAZ identificada, esses dados continuam prevalecendo e permanecem bloqueados contra edição (a leitura por visão não substitui fonte fiscal).
- Fotos (JPEG, PNG, WebP) e PDFs de notas fiscais e recibos sem XML/SEFAZ sugerem tipo, valor, data e favorecido (e chave de acesso quando legível) tanto na inclusão avulsa quanto na identificação em lote.
- Em recibos, a leitura identifica quem recebeu o pagamento (favorecido), e não quem pagou.
- Os campos lidos da imagem ficam claramente identificados como originados de imagem e podem ser revisados pelo operador antes de salvar.
- Se o provedor de IA falhar, estiver indisponível ou não configurado, o fluxo continua funcionando com fallback manual sem bloquear a inclusão do documento.

### Fora de escopo
- Substituir a leitura determinística de XML autorizado ou a consulta SEFAZ (identificada ou pública de NFC-e).
- Salvar documentos automaticamente sem revisão quando faltarem campos obrigatórios.

## Decisions settled with user before plan
- Fallback trigger: runs only when XML, SEFAZ, public NFC-e QR, and local OCR/PDF (`PhotoFields`/`ReciboFields`) did not produce a complete triple.
- Partial extraction: accept partial fields (populate whatever vision read so the operator only completes what is missing) and trigger identified SEFAZ lookup if vision extracts a valid 44-digit `chave`.
- `Tipo` (`Nota fiscal` / `Recibo`) during review: allow switching `Tipo` before saving whenever fields are not fiscal-locked by XML/SEFAZ.
- Visual origin stamp: reuse `ORIGIN_PHOTO` with existing `"Lido da foto"` stamp (editable fields, no AI jargon in UI).
- Provider layer: provider-agnostic port + OpenAI-compatible HTTP client (inactive when env var is unset, falling back cleanly to manual typing).
