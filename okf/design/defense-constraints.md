---
type: Decision
title: Restrições de defesa sobre os stats finais do build
description: Pedidos como "mantendo minhas defesas" viram restrições sobre os stats finais do build, em três modos, e descartam anúncios depois da avaliação.
tags: [trade, constraints]
timestamp: 2026-12-27T00:00:00Z
---

# Contexto

Os pesos da busca somam ganhos e perdas: um anel que tira 30% de resistência a fogo
e dá muito DPS ainda pode ganhar no ranking. "Manter as defesas" precisa ser uma
garantia, não um peso.

# Decisão

As restrições valem para os **stats finais do build** depois de equipar o anúncio,
não para os mods do item. Um anel com 15% de fogo e 15% em todas as elementais
substitui um com 30% de fogo, se o total final não cair.

Três modos; o Claude escolhe pelo pedido. Quando ele não fala de defesa, vale o `cap`
(decisão do dono, 2026-12-27): a defesa pode cair em troca de dano, as resistências
elementais não. A de caos também pode cair.

| Modo | Regra | Exemplo de pedido |
|------|-------|-------------------|
| Estrito (`strict`) | nenhum stat defensivo cai (resistências, vida, ES, armadura, evasão, EHP) | "mantendo minhas defesas" |
| Cap (`cap`) | as resistências continuam no cap; overcap e o resto podem cair | "mantendo as resistências capadas" |
| Agregado (`aggregate`) | EHP e max hit por tipo de dano não caem; perder um pouco de resistência é aceitável se outra coisa compensar | "sem perder defesa no geral" |

# Como funciona

- Cada anúncio já é avaliado no build, com o delta de cada stat; o que viola a
  restrição é **descartado** depois da avaliação. Conta o item como vai ficar, com anoint,
  qualidade e [runas](trade-search-defaults.md): ele só é descartado se nenhuma das formas de
  preencher os sockets mantém a restrição, então uma runa pode salvar um anúncio, e nunca
  derruba um que passa como está à venda.
- No `strict`, cada resistência conta com o valor e com o total antes do cap. O excesso
  sozinho não serve: ele também cai quando o máximo sobe. Um anel que leva fogo de 78% para
  79%, com o excesso de 10 para 9, fica.
- No `cap`, uma resistência que está no cap hoje não pode ficar abaixo do **valor** de hoje,
  mesmo que o cap novo seja menor. As que estão abaixo do cap podem cair.
- Para cada anúncio descartado, por qualquer motivo, a ferramenta busca outros da mesma
  busca, 10 por vez, até completar o `limit`, respeitando o limite de requisições. Só há os
  ids que o site devolveu, [50 no máximo](../pob/trade-pipeline.md); quando acabam, a saída
  avisa, em `searchWarnings`.
- A query não muda com a restrição. Exigir na busca os mods correspondentes (stats pseudo de
  total de resistência, por exemplo), para vir menos lixo, continua sendo só uma ideia.

# Limites

O `strict` e o `aggregate` usam o TotalEHP do PoB, que tem dois defeitos
([pipeline de trade](../pob/trade-pipeline.md)):

- O **Runic Ward** infla o EHP, então fica fora da comparação, antes e depois do anúncio, a
  menos que o pedido tenha `includeRunicWard: true`. É a mesma conta do
  [ganho ponderado](trade-search-defaults.md). Com ele ligado, um anúncio com Runic Ward pode
  esconder uma perda de EHP, e se o item equipado tem Runic Ward, quase todo anúncio sem ele
  cai. O `cap` não muda: o Runic Ward não altera as resistências.
- Um **salto** no EHP continua valendo: pode manter um anúncio que perde defesa ou, se o
  build atual estiver num salto, descartar os bons.
