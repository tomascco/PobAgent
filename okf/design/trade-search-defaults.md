---
type: Decision
title: Contrato e padrões da busca no trade
description: As opções da busca seguem o StartQuery do PoB mais restrições; padrões de liga, tipo de venda e pesos; saída com o delta de cada stat por anúncio.
tags: [trade, cli]
timestamp: 2026-12-27T00:00:00Z
---

# Entrada

- O dono fala em linguagem natural; o Claude monta um JSON no formato das opções
  que `TradeQueryGenerator:StartQuery(slot, options)` já aceita
  ([pipeline de trade](../pob/trade-pipeline.md)): `statWeights`, `maxPrice`,
  `maxPriceType`, `maxLevel`, `sockets`, `includeCorrupted`, `includeRunes`,
  `includeMirrored`, `jewelType`, `requiredMods`, `blockedMods`, `special`.
- Mais dois campos da própria ferramenta, que o `StartQuery` não conhece: `constraints`
  ([restrições de defesa](defense-constraints.md)) e `includeRunicWard`.
- Mods obrigatórios usam o id de trade, achado com `pob-agent mods <texto>`.
- Todos os slots que o `StartQuery` suporta entram na v1 (equipamentos, joias, os
  casos especiais como Megalomaniac).
- **Joias**: o `slot` é `Jewel <id do nó>` num soquete da árvore, só enquanto alocado, ou
  `<slot> Jewel Socket <n>` no soquete de um item. Vai junto um destes dois campos, que os
  outros slots recusam:
  - `jewelType`: `Base` (joia comum) ou `Radius` (Time-Lost, com raio).
  - `special`: `{"itemName": ...}` com `Megalomaniac`, `Heart of the Well`,
    `Against the Darkness` ou `Pale Sovereign's Demand`. Megalomaniac e Pale Sovereign's
    Demand só existem corrompidos, então `includeCorrupted: false` é erro com eles.

  Os erros listam os soquetes do build, ou os que aceitam a joia pedida.

# Padrões

- **Liga**: a atual, de `api/trade2/data/leagues`, com opção de sobrescrever.
- **Tipo de venda**: o padrão do PoB.
- **Pesos**: FullDPS ×1 + TotalEHP ×0,5 (o padrão do PoB); o Claude ajusta pelo
  pedido ("quero mais defesa").
- **Peso mínimo**: a busca começa em um valor acima de zero, mesmo com o slot vazio, e o
  ajusta até a lista vir completa ([como](../pob/trade-pipeline.md#peso-mínimo)).
- **Corrompidos e mirrored**: entram na busca por padrão, como na janela do PoB, e o
  pedido pode desligar cada um. Desligar os corrompidos tira os itens da busca, não só o
  peso dos mods de corrupção, que é o que a opção do PoB faz. Custo de deixar ligado:
  cabem uns 32 mods na query, e os de corrupção tomam o lugar dos que contribuem menos.
  No `Ring 1` do `curses`, a vida máxima sai da query.
- **Runic Ward**: fica fora dos pesos por padrão, porque o PoB
  [infla o EHP](../pob/trade-pipeline.md) com ele; o pedido religa com
  `includeRunicWard: true`. Fora dos pesos, o Runic Ward do item equipado também não conta
  no mínimo da query: ele nunca fica abaixo da metade da pontuação do item atual, e os outros
  mods não alcançariam esse valor. Se só mods de Runic Ward melhoram os stats pedidos, o erro
  `no_weighted_mods` avisa. `requiredMods` e `blockedMods` aceitam esses mods sempre.

# Saída

- 10 anúncios por padrão, até ~50 por parâmetro, respeitando o limite de
  requisições. O PoB busca só 10.
- Para cada anúncio: preço convertido em exalted, chaos e divine, ganho ponderado,
  ganho por orb em cada uma das três e o delta de **cada stat que mudou** (DPS, EHP,
  vida, resistências etc., como o tooltip de comparação do PoB). Não basta devolver
  os pesos: o dono quer os resultados para escolher.
- As três moedas, e não só divine como no PoB, são decisão do dono: com poucos chaos
  na mão, custo-benefício em divine não diz nada. Outras moedas podem vir depois.
- O Runic Ward também fica fora do ganho ponderado e das
  [restrições de defesa](defense-constraints.md), a menos que o pedido tenha
  `includeRunicWard: true`; o do item substituído não conta como perda. A lista de stats
  que mudaram mostra o que o PoB calcula, com ele.
- **Anoint e qualidade** (decisão do dono): o anúncio é avaliado como vai ficar depois da
  compra, e o campo `adjusted` diz o que mudou ([CLI](cli-first.md)). Corrompido, mirrored
  ou sanctified não aceita mudança, então é avaliado como está à venda.
  - Anoint: amuleto, ou outro item que aceite anoint, recebe o do item equipado no lugar do
    seu. Se o equipado não tem, o anúncio fica com o próprio. Quando o equipado tem mais
    anoints do que cabem no anúncio (Strugglescream tem até 4), entram só os primeiros.
  - Qualidade: arma ou armadura com menos de 20% conta com 20%; acima disso, mantém. Frascos
    e charms ficam como estão à venda.
- **Runas e catalisadores**: como estão à venda. A janela do PoB pode copiar as runas
  atuais antes de avaliar, então os números podem diferir dos dela.
- Ordenado pelo ganho ponderado. A recomendação final é do Claude, com o contexto da
  conversa.
