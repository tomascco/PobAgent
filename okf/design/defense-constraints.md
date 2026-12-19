---
type: Decision
title: Restrições de defesa sobre os stats finais do build
description: Pedidos como "mantendo minhas defesas" viram restrições sobre os stats finais do build, em três modos, e descartam anúncios depois da avaliação.
tags: [trade, constraints]
timestamp: 2026-12-19T00:00:00Z
---

# Contexto

Os pesos da busca somam ganhos e perdas: um anel que tira 30% de resistência a fogo
e dá muito DPS ainda pode ganhar no ranking. "Manter as defesas" precisa ser uma
garantia, não um peso.

# Decisão

As restrições valem para os **stats finais do build** depois de equipar o anúncio,
não para os mods do item. Um anel com 15% de fogo e 15% em todas as elementais
substitui um com 30% de fogo, se o total final não cair.

Três modos; o Claude escolhe pelo pedido e **pergunta quando for ambíguo**:

| Modo | Regra | Exemplo de pedido |
|------|-------|-------------------|
| Estrito | nenhum stat defensivo cai (resistências, vida, ES, armadura, evasão, EHP) | "mantendo minhas defesas" |
| Cap | as resistências continuam no cap; overcap e o resto podem cair | "mantendo as resistências capadas" |
| Agregado | EHP e max hit por tipo de dano não caem; perder um pouco de resistência é aceitável se outra coisa compensar | "sem perder defesa no geral" |

# Como funciona

- Cada anúncio já é avaliado no build, com o delta de cada stat; o que viola a
  restrição é **descartado** depois da avaliação.
- Quando dá, a busca também exige os mods correspondentes (stats pseudo de total de
  resistência, por exemplo) para vir menos lixo.
- Se muitos anúncios caírem, a ferramenta busca mais páginas, respeitando o limite
  de requisições.
