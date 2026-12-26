---
type: Decision
title: O build entra pelo XML que a GUI salva
description: A ferramenta lê o XML do build de uma pasta configurável, por padrão a pasta Builds do portable em uso; não há sincronização ao vivo com a GUI.
tags: [input, gui]
timestamp: 2026-12-26T00:00:00Z
---

# Decisão

- O dono roda o PoB portable pelo Wine, a partir de
  `~/Downloads/PathOfBuildingCommunity-PoE2-Portable (2)/` (versão 0.28.1). No modo
  portable os builds ficam em `Builds/` ao lado do executável.
- A ferramenta lê `<pasta de builds>/<nome>.xml`. A pasta é configurável pela
  variável `POB_AGENT_BUILDS_DIR`, com esse caminho como padrão. Não há arquivo de
  config: `~/.config/pob-agent/` é só do token, que os agentes não leem.
- O build principal do dono é o `curses` (Blood Mage, Dark Consequences), desde
  2026-12-26. Sem outro nome no pedido, é dele que se trata.
- Não há ponte com a GUI aberta: o dono salva com Ctrl+S antes de pedir uma busca.
- Na v1 a ferramenta **nunca escreve** na pasta de builds.

# Cuidado

O PoB carrega qualquer texto sem dar erro: lixo, arquivo vazio ou build de PoE1 viram
um personagem vazio de nível 1, com stats plausíveis. A ferramenta valida o
XML antes de carregar: raiz `PathOfBuilding2` com um elemento `Build` dentro. O parser
é o do próprio PoB, por isso a validação vem depois do boot.

Se o portable e o submodule `pob/` estiverem em versões diferentes, os números podem
não bater com a GUI ([layout do repositório](repository-layout.md)).
