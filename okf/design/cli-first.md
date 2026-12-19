---
type: Decision
title: CLI com saída JSON primeiro, MCP depois
description: A v1 é uma CLI que o Claude chama pelo Bash; um servidor MCP pode vir depois como camada fina sobre o mesmo núcleo.
tags: [interface, cli]
timestamp: 2026-12-19T00:00:00Z
---

# Decisão

A v1 é uma **CLI** (`pob-agent`) com saída JSON, chamada pelo Claude via Bash. O
núcleo em Lua fica separado da camada de linha de comando, para um servidor MCP
(stdio, JSON-RPC com o `dkjson` que o PoB já traz) poder ser só outra camada depois.

# Por quê

- A CLI se testa direto no terminal; um MCP precisa ser reconectado no Claude Code a
  cada mudança de código, e o protocolo aumenta a superfície de bugs.
- O custo da CLI é refazer o boot do PoB a cada comando. Numa busca no trade, que
  leva dezenas de segundos pelo limite de requisições do site, isso pesa pouco.

# Comandos da v1

- `stats`: os stats de um build, os mesmos que a GUI grava no XML; com `--check`,
  confere a [paridade](../workflow/parity-check.md).
- `mods <texto>`: acha o id de trade de um mod, para mods obrigatórios ou
  bloqueados.
- `trade`: a busca ([padrões](trade-search-defaults.md),
  [restrições](defense-constraints.md)).
- `login`: o fluxo OAuth ([login](trade-auth.md)).
