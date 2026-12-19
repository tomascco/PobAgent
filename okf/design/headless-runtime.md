---
type: Decision
title: LuaJIT nativo carregando o PoB headless
description: A ferramenta roda o motor do PoB em LuaJIT nativo no Linux, sem Wine, e resolve as lacunas do headless no próprio loader.
tags: [runtime, lua, pob]
timestamp: 2026-12-19T00:00:00Z
---

# Decisão

O motor de cálculo do PoB é Lua puro; só o host gráfico (`Path of Building-PoE2.exe`
+ `SimpleGraphic.dll`) é Windows. A ferramenta roda no **LuaJIT do sistema**, com o
diretório de trabalho em `pob/src` (o PoB abre arquivos por caminho relativo, como
`Data/QueryMods.lua`), e carrega o PoB pelo
[HeadlessWrapper](../pob/headless-wrapper.md) ou por um loader nosso equivalente.

# O que o nosso loader resolve (sem editar `pob/`)

- **Linha `#@`**: os arquivos de entrada do PoB (`HeadlessWrapper.lua`,
  `Launch.lua` e outros) começam com `#@`. O LuaJIT do sistema
  (2.1.1795877850) não pula essa linha e falha com `unexpected symbol near '#'`; o
  `lua5.1` pula. O loader precisa remover a primeira linha ao carregar esses
  arquivos.
- **`Inflate`/`Deflate`**: retornam `""` no stub. Implementar com zlib via FFI
  (`libz.so` existe no sistema).
- **Rede**: `launch:DownloadPage` usa lcurl dentro de `LaunchSubScript`, que é
  no-op. Trocar por `curl` como subprocesso.
- **Corrotinas**: o gerador de query do trade avança em `main.onFrameFuncs`
  ([pipeline de trade](../pob/trade-pipeline.md)); o loader roda `OnFrame` até a
  corrotina terminar.
- **Popups**: `main:OpenPopup`/`ClosePopup` chamados pelo gerador viram stubs.
- **`LUA_PATH`** inclui `pob/runtime/lua/?.lua` (xml, base64, dkjson, sha1/sha2).

# Dependências do sistema (pacman)

- `lua51-luautf8`: o único módulo C que o PoB exige. **Não** é o `lua-luautf8`,
  que é para Lua 5.4 e não carrega no LuaJIT. A imagem de testes do PoB usa a
  0.1.6; o pacote é 0.3.0 — a [paridade](../workflow/parity-check.md) pega
  diferenças.
- `busted` e `luacheck`, para os [guardrails](../workflow/esteira.md).

# Custo

O boot carrega ~40 módulos de dados, o `ModCache.lua` (1,7 MB) e a árvore passiva
via `loadstring`. Cada recálculo roda `buildOutput` duas vezes (MAIN e CALCS), mais
uma para a calculadora de what-if. O tempo de boot ainda não foi medido (a primeira
tentativa parou no `lua-utf8` ausente).
