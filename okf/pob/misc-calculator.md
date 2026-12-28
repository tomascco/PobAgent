---
type: Reference
title: Calculadora de what-if (getMiscCalculator)
description: calcs.getMiscCalculator(build) devolve uma função que calcula o build com um override (item trocado, nós a mais ou a menos) sem alterar o build.
tags: [pob, calcs, what-if]
timestamp: 2026-12-28T00:00:00Z
resource: pob/src/Modules/Calcs.lua
---

# API

- `calcs.getMiscCalculator(build)` (`Modules/Calcs.lua`) devolve
  `calcFunc(override, useFullDPS, fastCalcOptions, skipEHP)` e o output base.
- Campos do override (`CalcOverride`): `addNodes`, `removeNodes`,
  `repSlotName` + `repItem`, `toggleFlask`/charm, `conditions`, `weaponSet`,
  `mainSocketGroup` e outros.
- Fica em cache por build: `build.calcsTab:GetMiscCalculator()`.
- O output não tem tudo o que o `stats` imprime. Faltam as somas `Spec:*Inc` e, sem
  skill no Full DPS, `SkillDPS`, `FullDPS` e `FullDotDPS`, que só o `calcs.buildOutput`
  acrescenta.

# Limites

- **Trocar uma Undying Hate** (joia Timeless) subestima o ganho: o override tira a joia, mas
  os passivos que ela mudou na árvore continuam mudados. No `curses`, com ela no soquete
  61419 e uma Emerald no lugar, a calculadora dá 266.162 de TotalDPS e o `stats` do build já
  trocado dá 281.629 (2026-12-27). Com a Heroic Tragedy os dois deram o mesmo.

- **Só troca um item por vez**, por isso o `pob-agent simulate` não a usa. O
  `agent/src/simulation.lua` muda a aba de itens em memória e chama `CalcsTab:BuildOutput`,
  depois de limpar `lastWeaponFlagState` e `charmLimit`, para o PoB agir como ao abrir o build.
  A troca da Undying Hate dá ali o mesmo que o `stats`. Conferir ao mover o pin do PoB.

# Quem usa

- Os deltas nos tooltips de árvore e itens (`TreeTab.lua`, `ItemsTab.lua`) e o
  "node power" (`CalcsTab` `PowerBuilder`).
- O trade: pesos dos mods e avaliação dos anúncios
  ([pipeline de trade](trade-pipeline.md)).
- O `agent/src/calculation.lua`, que dá o ganho e os stats de cada troca ao `pob-agent trade` e
  ao `pob-agent anoints`. Dois cuidados:
  - Ele completa o que falta no output repetindo cinco fórmulas do `calcs.buildOutput`:
    conferir ao mover o pin do PoB. Os 30 anúncios gravados deram os mesmos stats que o
    `stats` numa cópia do build com o item (2026-12-26).
  - Para deixar o Runic Ward fora do ganho e das
    [restrições](../design/defense-constraints.md), usa uma segunda calculadora, sobre um build
    com -100% MORE de `Ward`. Um override de 0 não basta: o PoB ainda soma o de cada
    peça de armadura.
- O `agent/src/loader.lua` limpa o cache de joias de raio
  (`GlobalCache.cachedData[modo].radiusJewelData`) a cada `calcs.initEnv`. Sem isso, depois
  de trocar uma joia Time-Lost, o primeiro passivo ainda recebe os mods da anterior, o que
  cortou um peso pela metade num teste. Conferir ao mover o pin do PoB.
- Formatação dos deltas: `buildMode:CompareStatList` e `AddStatComparesToTooltip`.
- Teste de referência: `spec/System/TestMiscCalculator_spec.lua`.
