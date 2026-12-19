---
type: Playbook
title: Paridade com a GUI
description: Antes de ligar o trade, a ferramenta precisa calcular Life, EHP e DPS iguais aos da GUI para o mesmo build.
tags: [verification, workflow]
timestamp: 2026-12-19T00:00:00Z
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
