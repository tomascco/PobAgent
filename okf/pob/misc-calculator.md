---
type: Reference
title: Calculadora de what-if (getMiscCalculator)
description: calcs.getMiscCalculator(build) devolve uma função que calcula o build com um override (item trocado, nós a mais ou a menos) sem alterar o build.
tags: [pob, calcs, what-if]
timestamp: 2026-12-19T00:00:00Z
resource: pob/src/Modules/Calcs.lua
---

# API

- `calcs.getMiscCalculator(build)` (`Modules/Calcs.lua`) devolve
  `calcFunc(override, useFullDPS, fastCalcOptions, skipEHP)` e o output base.
- Campos do override (`CalcOverride`): `addNodes`, `removeNodes`,
  `repSlotName` + `repItem`, `toggleFlask`/charm, `conditions`, `weaponSet`,
  `mainSocketGroup` e outros.
- Fica em cache por build: `build.calcsTab:GetMiscCalculator()`.

# Quem usa

- Os deltas nos tooltips de árvore e itens (`TreeTab.lua`, `ItemsTab.lua`) e o
  "node power" (`CalcsTab` `PowerBuilder`).
- O trade: pesos dos mods e avaliação dos anúncios
  ([pipeline de trade](trade-pipeline.md)).
- Formatação dos deltas: `buildMode:CompareStatList` e `AddStatComparesToTooltip`.
- Teste de referência: `spec/System/TestMiscCalculator_spec.lua`.
