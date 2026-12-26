---
type: Decision
title: CLI com saída JSON primeiro, MCP depois
description: A v1 é uma CLI que o Claude chama pelo Bash; um servidor MCP pode vir depois como camada fina sobre o mesmo núcleo.
tags: [interface, cli]
timestamp: 2026-12-26T00:00:00Z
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
- Códigos do `trade`: `invalid_request` (a mensagem nomeia o campo do pedido),
  `request_unreadable`, `no_weighted_mods` (nenhum mod do slot melhora os stats
  pedidos), `query_failed` (erro dentro do gerador do PoB) e `search_unavailable`
  (sem `--query-only`, enquanto a busca não existe).
- Códigos do `mods`: `usage`, `pob_missing`, `unknown_category` (a mensagem lista as
  categorias) e `pob_data_failed` (um arquivo de dados do PoB não pôde ser lido).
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
- **Argumentos**: `lua51-argparse`. A ajuda dele fica desligada, porque é texto puro
  e o stdout só leva JSON. O `stats` recusa `-` e `--`; o `mods` aceita os dois, para
  buscar um texto que começa com hífen (`pob-agent mods -- "-#"`); o `trade` aceita `-`
  só no `--request`, para ler o pedido da entrada padrão.
- **XML**: o `xml` que o PoB traz. É o parser que vai ler o build de qualquer jeito,
  então a ferramenta e o PoB concordam sobre o que é um arquivo válido.

# Comandos da v1

- `stats`: os stats de um build, os mesmos que a GUI grava no XML; com `--check`,
  confere a [paridade](../workflow/parity-check.md).
- `mods <texto> [--category <categoria>]`: acha o id de trade de um mod, para mods
  obrigatórios ou bloqueados. Todas as palavras do texto precisam aparecer no mod, em
  qualquer ordem. A saída é `{"mods": [{"tradeId", "text", "kind", "categories"}]}`,
  com `kind` igual a `explicit`, `implicit`, `rune` ou `corrupted`. As categorias
  `1HWeapon`, `2HWeapon`, `Shield` e `AnyJewel` incluem tudo o que as categorias
  contidas nelas têm. Não roda o motor do PoB, só lê os dados, e completa as
  [lacunas da tabela dele](../pob/trade-pipeline.md). Ficam de fora os anoints
  ("Allocates X"); mods que só uma essência corrompida põe no item aparecem sem essa
  categoria.
- `trade <build> --request <arquivo|->`: a busca ([padrões](trade-search-defaults.md),
  [restrições](defense-constraints.md)). Com `--query-only`, o único modo por enquanto,
  imprime a query sem usar a rede: `{"build", "slot", "query", "mods", "statWeights",
  "fullDpsSource"}`. Cada item de `mods` tem `tradeId`, `text`, `weight` e
  `contribution`, em ordem de contribuição, e só entram os que couberam na query.
  `fullDpsSource` (`fullDps` ou `mainSkill`) aparece quando o FullDPS entra nos pesos:
  sem skill marcada no Full DPS, o PoB pesa o dano da skill principal. `constraints`,
  `limit` e `league` são validados, mas não têm efeito aqui.
- `login`: o fluxo OAuth ([login](trade-auth.md)).
