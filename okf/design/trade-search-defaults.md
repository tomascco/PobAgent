---
type: Decision
title: Contrato e padrões da busca no trade
description: As opções da busca seguem o StartQuery do PoB mais restrições; padrões de liga, tipo de venda e pesos; saída com o delta de cada stat por anúncio.
tags: [trade, cli]
timestamp: 2026-12-26T00:00:00Z
---

# Entrada

- O dono fala em linguagem natural; o Claude monta um JSON no formato das opções
  que `TradeQueryGenerator:StartQuery(slot, options)` já aceita
  ([pipeline de trade](../pob/trade-pipeline.md)): `statWeights`, `maxPrice`,
  `maxPriceType`, `maxLevel`, `sockets`, `includeCorrupted`, `includeRunes`,
  `includeMirrored`, `jewelType`, `requiredMods`, `blockedMods`, `special`.
- Mais um campo `constraints` ([restrições de defesa](defense-constraints.md)).
- Mods obrigatórios usam o id de trade, achado com `pob-agent mods <texto>`.
- Todos os slots que o `StartQuery` suporta entram na v1 (equipamentos, joias, os
  casos especiais como Megalomaniac).

# Padrões

- **Liga**: a atual, de `api/trade2/data/leagues`, com opção de sobrescrever.
- **Tipo de venda**: o padrão do PoB.
- **Pesos**: FullDPS ×1 + TotalEHP ×0,5 (o padrão do PoB); o Claude ajusta pelo
  pedido ("quero mais defesa").
- **Corrompidos e mirrored**: entram na busca por padrão, como na janela do PoB, e o
  pedido pode desligar cada um. Desligar os corrompidos tira os itens da busca, não só o
  peso dos mods de corrupção, que é o que a opção do PoB faz.
- **Runic Ward**: fica fora dos pesos por padrão, porque o PoB
  [infla o EHP](../pob/trade-pipeline.md) com ele; o pedido pode religar.
- Estes dois padrões foram decididos em 2026-12-26 e ainda não estão no código: o
  `trade` deixa corrompidos e mirrored desligados e pesa o Runic Ward.

# Saída

- 10 anúncios por padrão, até ~50 por parâmetro, respeitando o limite de
  requisições. O PoB busca só 10.
- Para cada anúncio: preço convertido em divine, ganho ponderado, ganho por divine
  e o delta de **cada stat que mudou** (DPS, EHP, vida, resistências etc., como o
  tooltip de comparação do PoB). Não basta devolver os pesos: o dono quer os
  resultados para escolher.
- Ordenado pelo ganho ponderado. A recomendação final é do Claude, com o contexto da
  conversa.
