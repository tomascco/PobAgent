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
não bater com a GUI ([layout do repositório](repository-layout.md)). O `stats` mostra as duas em
`pobVersion` e avisa em `warnings` quando diferem:

- A do portable vem do `manifest.xml` da pasta que contém a pasta do build. É o único arquivo de lá
  que a ferramenta abre além do build: o `Settings.xml`, ao lado, guarda o token.
- Sem esse arquivo, ou sem versão nele, não há aviso nem erro. É o caso de uma cópia do build, de um
  build numa subpasta de `Builds/` e do PoB instalado no Windows, que guarda os builds em Documents.
- Também não há aviso quando a versão da própria ferramenta não é conhecida (`?`): nada diz que as
  duas diferem.
- O aviso não muda o código de saída nem o `--check`, que compara os mesmos stats.
