---
type: Reference
title: Modelo do build no PoB
description: Onde o build vive em memória, onde ficam os resultados dos cálculos, como editar e recalcular, e como entra e sai em XML.
tags: [pob, build]
timestamp: 2026-12-19T00:00:00Z
resource: pob/src/Modules/Build.lua
---

# Estrutura

- `Modules/Build.lua`: `buildMode:Init(dbFileName, buildName, buildXML, ...)`.
  Abas: `importTab`, `notesTab`, `partyTab`, `configTab`, `itemsTab`, `treeTab`,
  `skillsTab`, `calcsTab`, `compareTab`. `build.spec` é a árvore passiva ativa.

# Resultados

- `CalcsTab:BuildOutput` roda `calcs.buildOutput(build, "MAIN")`;
  `build.calcsTab.mainOutput` é `mainEnv.player.output` (Life, TotalDPS, FullDPS,
  TotalEHP, resistências...).
- Recalcular: `build.buildFlag = true` e `runCallback("OnFrame")`. Para simular sem alterar o build, use a [calculadora de what-if](misc-calculator.md).

# Editar (fora da v1, mas já mapeado)

- Árvore: `spec:AllocNode(spec.nodes[id])`, `DeallocNode`, `ResetNodes`,
  `SelectClass`, `SelectAscendClass` (`Classes/PassiveSpec.lua`).
- Itens: `itemsTab:CreateDisplayItemFromRaw(texto)` com o texto copiado do jogo,
  `AddDisplayItem`, `AddItem`, `EquipItemInSet`, ou `slots[nome]:SetSelItemId(id)`.
- Gemas: `skillsTab:PasteSocketGroup("Gema 20/0  1")`.
- Config: `configTab.input[var]` e `configTab:BuildModList()`.

# Entrada e saída

- XML: `build:SaveDB(nome)` devolve o XML (raiz `PathOfBuilding2`); `LoadDB`,
  `LoadDBFile`, `SaveDBFile`.
- Import code: base64 url-safe de `Deflate(SaveDB("code"))`
  (`Classes/ImportTab.lua`). Precisa de `Inflate` real no headless.
- `Modules/Main.lua` aceita `arg[1]` como URL de build de site, não como arquivo.
