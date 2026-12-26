---
type: Decision
title: LuaJIT nativo carregando o PoB headless
description: A ferramenta roda o motor do PoB em LuaJIT nativo no Linux, sem Wine, e resolve as lacunas do headless no próprio loader.
tags: [runtime, lua, pob]
timestamp: 2026-12-26T00:00:00Z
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
  `lua5.1` pula. O loader troca esses dois caracteres por `--` ao carregar o
  arquivo, e os números de linha não mudam.
- **Log e tecla de erro**: o `print` do PoB vai para o stderr, porque o stdout é só
  do JSON. Se o PoB não inicia, o wrapper pede uma tecla; o loader faz o `io.read`
  voltar na hora e devolve o erro.
- **`Settings.xml`**: guarda o token da GUI e nunca é aberto. Há duas barreiras:
  `LoadSettings`, `LoadSharedItems` e `SaveSettings` viram stubs assim que
  `Modules/Main` é carregado, antes do `main:Init`
  ([por que tão cedo](../pob/headless-wrapper.md)); e o `io.open` recusa qualquer
  `Settings.xml` e qualquer modo de escrita. Esta segunda fica em `guard.lua`, não no
  loader, e vale desde o início do processo: o build da linha de comando é lido antes
  do boot, e também poderia ser um `Settings.xml`.
- **Linha de comando**: o PoB vê um `arg` vazio. Ele leria o primeiro argumento como
  link de build para importar.

O `mods` não precisa do motor: o `loader.data` lê só os arquivos de `pob/src/Data`
pedidos, sem boot, com as mesmas proteções (a linha `#@`, o `print` no stderr e a
leitura pelo `io.open` vigiado).

Ficam para a busca no trade, ainda não implementados:

- **`Inflate`/`Deflate`**: retornam `""` no stub. Implementar com o `lua51-zlib` do
  pacman, não com zlib via FFI.
- **Rede**: `launch:DownloadPage` usa lcurl dentro de `LaunchSubScript`, que é
  no-op. Trocar por `curl` como subprocesso.
- **Corrotinas**: o gerador de query do trade avança em `main.onFrameFuncs`
  ([pipeline de trade](../pob/trade-pipeline.md)); o loader roda `OnFrame` até a
  corrotina terminar.
- **Popups**: `main:OpenPopup`/`ClosePopup` chamados pelo gerador viram stubs.

O loader também põe `pob/runtime/lua/?.lua` no `package.path` (xml, base64, dkjson,
sha1/sha2).

# Dependências do sistema (pacman)

- `lua51-luautf8`: o único módulo C que o PoB exige. **Não** é o `lua-luautf8`,
  que é para Lua 5.4 e não carrega no LuaJIT. A imagem de testes do PoB usa a
  0.1.6; o pacote é 0.3.0 — a [paridade](../workflow/parity-check.md) pega
  diferenças.
- `lua51-dkjson`, `lua51-filesystem`, `lua51-penlight` e `lua51-argparse`, usados pela
  CLI ([por quê](cli-first.md)). Os três primeiros já vêm como dependências do
  `lua51-busted`.
- `busted` e `luacheck`, para os [guardrails](../workflow/esteira.md).

# Custo

O boot carrega ~40 módulos de dados, o `ModCache.lua` (1,7 MB) e a árvore passiva
via `loadstring`. Cada recálculo roda `buildOutput` duas vezes (MAIN e CALCS), mais
uma para a calculadora de what-if. Medido em
2026-12-19: boot de ~1,5 s e ~0,25 s para carregar um build.
