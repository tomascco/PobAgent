---
type: Reference
title: Calculadora de what-if (getMiscCalculator)
description: calcs.getMiscCalculator(build) devolve uma função que calcula o build com um override (item trocado, nós a mais ou a menos) sem alterar o build.
tags: [pob, calcs, what-if]
timestamp: 2026-12-26T00:00:00Z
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

# Quem usa

- Os deltas nos tooltips de árvore e itens (`TreeTab.lua`, `ItemsTab.lua`) e o
  "node power" (`CalcsTab` `PowerBuilder`).
- O trade: pesos dos mods e avaliação dos anúncios
  ([pipeline de trade](trade-pipeline.md)).
- O `agent/src/evaluation.lua`, que avalia os anúncios do `pob-agent trade`. Dois
  cuidados:
  - Ele completa o que falta no output repetindo cinco fórmulas do `calcs.buildOutput`:
    conferir ao mover o pin do PoB. Os 30 anúncios gravados deram os mesmos stats que o
    `stats` numa cópia do build com o item (2026-12-26).
  - Para deixar o Runic Ward fora do ganho e das
    [restrições](../design/defense-constraints.md), usa uma segunda calculadora, sobre um build
    com -100% MORE de `Ward`. Um override de 0 não basta: o PoB ainda soma o de cada
    peça de armadura.
- Formatação dos deltas: `buildMode:CompareStatList` e `AddStatComparesToTooltip`.
- Teste de referência: `spec/System/TestMiscCalculator_spec.lua`.
