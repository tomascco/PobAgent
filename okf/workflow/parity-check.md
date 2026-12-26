---
type: Playbook
title: Paridade com a GUI
description: Antes de ligar o trade, a ferramenta precisa calcular Life, EHP e DPS iguais aos da GUI para o mesmo build.
tags: [verification, workflow]
timestamp: 2026-12-26T00:00:00Z
---

# Por quê

O ranking do trade só vale se o cálculo headless for o mesmo da GUI. Versões
diferentes do PoB, o `lua51-luautf8` 0.3.0 no lugar do 0.1.6, ou um shim errado no
[runtime](../design/headless-runtime.md) mudariam os números sem dar erro.

# De onde vêm os números da GUI

Ao salvar, a GUI grava no XML do build os stats que calculou: `PlayerStat`,
`MinionStat` e `FullDPSSkill`. A ferramenta recalcula e compara com eles, então
ninguém precisa ditar números.

# Passos

1. Salvar o build na GUI (Ctrl+S).
2. Rodar `pob-agent stats <build> --check`: ele só lê o arquivo.
3. Tudo precisa bater. Se não bater, o trade não é ligado até achar a causa.

Repetir com outros builds e a cada atualização do PoB. A esteira faz a mesma
comparação com a cópia em `agent/spec/fixtures/gui-build.xml`; ao mover o submodule,
essa cópia precisa ser salva de novo pela GUI da versão nova.

# Medido

Em 2026-12-19, num protótipo com o PoB `v0.26.0` e uma cópia do
`contagion infernalista.xml`: os 117 `PlayerStat` saíram idênticos. Esse build não
tem `MinionStat` nem `FullDPSSkill`; a paridade desses dois ainda não foi provada.

Em 2026-12-20, ao mover o submodule para o `v0.27.0` (o código do portable atualizado é
idêntico ao da tag), um build salvo pela GUI 0.26 passou a divergir em 31 dos 117
stats. As duas causas são mudanças do PoB, não do runtime headless:

- As **recompensas de quest** saíram do Config e viraram nós da árvore passiva, sem
  migração: um build antigo perde os bônus (Spirit, resistências, vida) até os nós
  serem alocados na GUI. Com os nós equivalentes alocados numa cópia, todos os stats
  de defesa e recurso voltaram a bater; só os `Spec:*`, que somam o que está na
  árvore, mudam porque as quests agora contam ali.
- O PoB passou a aplicar o "Enemies you Curse have -3% to Chaos Resistance" do
  nó Void: cerca de 2% a mais de DPS no Soulrend.

Por isso um build salvo por uma versão anterior não serve para conferir paridade:
salve de novo na GUI da versão fixada antes de rodar o `--check`.

Com a fixture salva de novo pela GUI 0.27, já com os nós de quest, os 117 stats batem.

Em 2026-12-26, ao mover o submodule para a 0.28.1 (`60e8e7c4b`, com `Classes`, `Data` e
`Modules` idênticos aos do portable), os 99 stats do `curses`, salvo pela GUI 0.28.1,
batem. Ele passa a ser a fixture, sem o `lastCharacterHash` do `Import`, que
identifica o personagem e não entra no cálculo. A fixture anterior, salva pela 0.27,
divergia em 8 dos 117 stats, todos de dano e velocidade: o hit caiu 0,8% e o DPS subiu
2,7%. A causa exata no PoB não foi isolada.
