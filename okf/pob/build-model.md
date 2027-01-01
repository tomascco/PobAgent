---
type: Reference
title: Modelo do build no PoB
description: Onde o build vive em memória, onde ficam os resultados dos cálculos, como editar e recalcular, e como entra e sai em XML.
tags: [pob, build]
timestamp: 2027-01-01T00:00:00Z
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
- `build:Save(node)` preenche `node` com os stats que a GUI grava (`PlayerStat`,
  `MinionStat`, `FullDPSSkill`). Os valores passam por `tostring`, que corta em 14
  dígitos significativos. Para a precisão total, use o `Save` só para saber quais
  stats entram e leia o número em `mainOutput` (`mainOutput.Minion` para o minion,
  `mainOutput.SkillDPS` para o Full DPS, com `dps * count`).
- O nome de um `PlayerStat` é `stat` seguido de `childStat`, de `build.displayStats`;
  os demais vêm de `build.extraSaveStats`.
- Recalcular: `build.buildFlag = true` e `runCallback("OnFrame")`. Para simular sem alterar o build, use a [calculadora de what-if](misc-calculator.md).

# Afixos de um item

- `item.prefixes` e `item.suffixes` vêm das linhas `Prefix:` e `Suffix:` do texto, com o id do mod.
  Os dessacrados e os bloodmarked não estão ali: são só linhas marcadas com `{prefix}` ou `{suffix}`,
  com o texto de `ModVeiled.lua` ou `ModBloodmarked.lua`. O `show` os acha por esse texto exato.
- `prefixes.limit` e `suffixes.limit` só são o limite inteiro num item com `Crafted: true`. Nos
  outros, são o que o item soma ao limite normal.
- **Sem origem nem tier**: o mod que os dados não dão à base, a linha gravada com o valor já rolado, sem
  a faixa, e a de uma versão antiga do PoB, quando a faixa do mod mudou. Há uma assim no amuleto do
  `contagion infernalista`: o `SpellDamage4` era (27-32)% e hoje é (29-34)%.

# Passivas

- `mainEnv.allocNodes` tem as passivas da árvore e as de uma linha "Allocates". O keystone que um item,
  uma runa ou um modificador personalizado dá só pelo nome é um mod `Keystone` e nunca entra ali.
- O PoB calcula com um conjunto de armas por vez (`mainEnv.weaponSet`). O que as armas dos outros
  concedem só se acha nos itens.
- Uma passiva com pontos de um conjunto só conta nele, mesmo quando um item também a concede.
- O mod que uma joia dá a uma passiva de um conjunto leva a condição do conjunto da passiva, e não do
  soquete. O PoB conta até o de uma joia em soquete de outro conjunto, o que só um build importado tem.
- `node.finalModList` tem os mods da passiva e os das joias, já com o aumento que as joias dão aos
  notáveis, menos na passiva de um conjunto que não é o ativo. Os `node.mods` não têm o aumento.
- Quando a The Adorned aumenta uma joia, o PoB troca em cada mod o primeiro número do `parsedLine` pelo
  valor daquele mod. Uma linha de dois números fica errada: leia os valores nos mods.
- O soquete que a arma não tem fica com `inactive`, mas guarda o `selItemId`.
- Há passivas diferentes com o mesmo nome, como as duas Devastation: use o id.
- O PoB não sabe o que uma joia Timeless faz de um notável. O keystone trocado, ele sabe.

# Gemas

- `gemData.additionalGrantedEffects` tem as skills que a gema concede, mas também suportes internos,
  com `support`, como o `SupportBlasphemyPlayer`. Esses não são skills.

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
