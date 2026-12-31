---
type: Decision
title: Contrato e padrões da busca no trade
description: As opções da busca seguem o StartQuery do PoB mais restrições; padrões de liga, tipo de venda e pesos; saída com o delta de cada stat por anúncio.
tags: [trade, cli]
timestamp: 2026-12-28T00:00:00Z
---

# Entrada

Aqui está o porquê de cada escolha. Os campos, um a um, estão no
[`pob-agent trade --help`](cli-first.md#help).

- O dono fala em linguagem natural; o Claude monta um JSON no formato das opções
  que `TradeQueryGenerator:StartQuery(slot, options)` já aceita
  ([pipeline de trade](../pob/trade-pipeline.md)): `statWeights`, `maxPrice`,
  `maxPriceType`, `maxLevel`, `sockets`, `includeCorrupted`, `includeRunes`,
  `includeMirrored`, `jewelType`, `requiredMods`, `blockedMods`, `special`.
- Mais quatro campos da própria ferramenta, que o `StartQuery` não conhece: `constraints`
  ([restrições de defesa](defense-constraints.md)), `includeRunicWard`, `runes`, descrito nas
  runas, abaixo, e `unique`.
- **Único pelo nome**: `unique` leva o nome de um item único que cabe no slot, como
  `"Fireflower"`. A query tem o nome e a base atual dele, sem pesos nem filtro de raridade; cópias
  em base antiga, ou trocada por runeforge, não aparecem. Vai junto com os outros campos, e
  `statWeights` só ordena a saída. Um nome desconhecido, ou que não cabe no slot, é
  `invalid_request` e lista os que cabem. Em soquete de joia também é erro, que aponta para o
  `special`.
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
- **Ordem com `unique`**: do mais barato para o mais caro, numa busca só. Os `limit` primeiros são
  avaliados e saem do maior ganho para o menor. Para achar os de rolagem alta, o pedido exige o
  valor em `requiredMods`: no site, em 2026-12-30, havia 14968 Fireflowers, e 8534 com +4.
- **Peso mínimo**: a busca começa em um valor acima de zero, mesmo com o slot vazio, e o
  ajusta até a lista vir completa ([como](../pob/trade-pipeline.md#peso-mínimo)).
- **Corrompidos e mirrored**: entram na busca por padrão, como na janela do PoB, e o
  pedido pode desligar cada um. Desligar os corrompidos tira os itens da busca, não só o
  peso dos mods de corrupção, que é o que a opção do PoB faz. Custo de deixar ligado:
  cabem uns 32 mods na query, e os de corrupção tomam o lugar dos que contribuem menos.
  No `Ring 1` do `curses`, a vida máxima sai da query.
- **Runic Ward**: fica fora dos pesos por padrão, porque o PoB
  [infla o EHP](../pob/trade-pipeline.md) com ele; o pedido religa com
  `includeRunicWard: true`, campo que o `weights` também aceita. Fora dos pesos, o Runic Ward do item equipado também não conta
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
  compra, e o campo `adjusted` diz o que mudou. Corrompido, mirrored
  ou sanctified não aceita mudança, então é avaliado como está à venda.
  - Anoint: amuleto, ou outro item que aceite anoint, recebe o do item equipado no lugar do
    seu. Se o equipado não tem, o anúncio fica com o próprio. Quando o equipado tem mais
    anoints do que cabem no anúncio (Strugglescream tem até 4), entram só os primeiros.
    Se `requiredMods` tem um anoint, todo anúncio fica com o próprio, e `adjusted` não traz
    `anoint`: quem pede o anoint quer o item que já vem com ele. Em `blockedMods`, não muda nada.
  - Qualidade: arma ou armadura com menos de 20% conta com 20%; acima disso, mantém. Frascos
    e charms ficam como estão à venda.
- **Runas** (decisão do dono, 2026-12-27): um item bom não pode ficar de fora por causa dos
  sockets, e o dono tem runas comuns de sobra. O anúncio que aceita mudança é avaliado de três
  formas, e vale a de maior ganho: como está à venda, com as runas do item equipado e com as
  comuns que mais ajudam. O código é `agent/src/runes.lua`.
  - Comuns são as Greater Body, Desert, Glacial, Storm, Iron, Mind, Resolve, Robust e Adept.
    Outra runa só entra se o item equipado a tem ou se o pedido a nomeia.
  - Com menos sockets que o equipado, o anúncio conta com tantos quanto ele, até o limite da
    base, e só quando uma runa entra no socket novo. Com o slot vazio, conta com os que tem.
  - A runa que não cabe no tipo do item é pulada, e a presa ao socket fica.
  - Com um ou dois sockets livres, testa todas as combinações das comuns; com mais, escolhe um
    socket por vez.
  - Com `constraints`, só concorrem as formas que mantêm a restrição
    ([restrições](defense-constraints.md)).
  - Campo `runes` do pedido: `"best"` (o padrão), `"listed"` (só como está à venda) ou uma lista
    de nomes de runas do PoB, usadas em ordem mesmo que rendam menos. Só se elas quebram a
    restrição, e o anúncio a mantém como está à venda, vale o que está à venda.
  - Limites: as comuns ocupam todos os sockets livres, então não se testa manter uma runa boa
    do anúncio ao lado de uma comum, e esse anúncio pode valer mais do que a saída diz. As
    runas do anúncio são as que o PoB deduz das linhas; a que ele não reconhece conta como
    socket vazio. A lista de nomes não respeita o "Limited to: 1" de algumas runas.
- **Catalisadores**: como estão à venda.
- Ordenado pelo ganho ponderado. A recomendação final é do Claude, com o contexto da
  conversa.
