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

# Saída

- O stdout traz um único documento JSON; o log do PoB vai para o stderr.
- Erro: `{"error": {"code", "message"}}`. Saída 0 é sucesso, 1 erro e 2 uso
  errado; a 3 é divergência no `--check`, e o resto da saída continua sendo impresso.
- Códigos que o `stats` já usa: `usage`, `file_not_found`, `file_unreadable` (o caminho
  existe mas não dá para ler, como uma pasta, ou é um `Settings.xml`), `pob_missing` (submodule não baixado),
  `pob_start_failed`, `build_load_failed` e `stats_failed`. Do `--check`:
  `no_saved_stats` (salvar na GUI antes) e `invalid_saved_stats`. Da
  [entrada do build](build-input.md): `build_not_found` (a mensagem lista os builds),
  `builds_dir_unavailable`, `empty_build`, `invalid_xml` e `not_a_poe2_build`.
- Números saem com precisão total; `"inf"`, `"-inf"` e `"nan"` são strings, porque o
  JSON não tem esses valores.

# Bibliotecas

- **JSON**: `dkjson` do pacman (`lua51-dkjson`), não o que vem em `pob/runtime/lua`:
  o erro `pob_missing` precisa sair em JSON mesmo sem o submodule. O `json.lua` é só
  um adaptador, porque sozinho o `dkjson` escreve números com 14 dígitos e troca
  infinito e nan por `null`.
- **Pastas, caminhos e arquivos**: `lfs` (`lua51-filesystem`) e Penlight
  (`lua51-penlight`, módulos `pl.*`), em vez de declarar a libc pelo `ffi` ou
  remontar caminhos à mão.
- **Argumentos**: um comando só não paga uma biblioteca. Quando entrarem `mods`,
  `trade` e `login`, usar `lua51-argparse`.
- **XML**: o `xml` que o PoB traz. É o parser que vai ler o build de qualquer jeito,
  então a ferramenta e o PoB concordam sobre o que é um arquivo válido.

# Comandos da v1

- `stats`: os stats de um build, os mesmos que a GUI grava no XML; com `--check`,
  confere a [paridade](../workflow/parity-check.md).
- `mods <texto>`: acha o id de trade de um mod, para mods obrigatórios ou
  bloqueados.
- `trade`: a busca ([padrões](trade-search-defaults.md),
  [restrições](defense-constraints.md)).
- `login`: o fluxo OAuth ([login](trade-auth.md)).
