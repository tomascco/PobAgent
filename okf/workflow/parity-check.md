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

# Passos

1. Copiar um build real do dono (por exemplo `contagion infernalista.xml`) da pasta
   de builds do portable para um lugar de trabalho; nunca usar o original.
2. Rodar `pob-agent stats` na cópia.
3. Pedir ao dono os números da GUI do mesmo build: Life, EHP total e DPS (o mesmo
   skill principal e a mesma config).
4. Tudo precisa bater. Se não bater, o trade não é ligado até achar a causa.
