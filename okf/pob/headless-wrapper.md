---
type: Reference
title: HeadlessWrapper do PoB
description: src/HeadlessWrapper.lua carrega o PoB sem GUI substituindo a API do SimpleGraphic por stubs; é o que os testes do PoB usam.
tags: [pob, headless, lua]
timestamp: 2026-12-27T00:00:00Z
resource: pob/src/HeadlessWrapper.lua
---

# O que faz

- Executa `_SimpleGraphic.def.lua`, que define toda a API do host como stubs:
  callbacks, desenho, imagens, arquivos, teclado, clipboard, `Deflate`/`Inflate`,
  sub-scripts, `LoadModule`/`PLoadModule`, console, `SpawnProcess`, `OpenURL`,
  `GetTime`.
- Executa `Launch.lua`, roda `OnInit` e um `OnFrame`.
- Expõe as globais `build` (`main.modes["BUILD"]`, ver [modelo do build](build-model.md)), `newBuild()`,
  `loadBuildFromXML(xml, nome)`, `loadBuildFromJSON(json)`, `runCallback(nome)`,
  `main`.

# Lacunas

- `Inflate`/`Deflate` retornam `""` (há um TODO para zlib via FFI): import code não
  funciona. O loader do PobAgent implementa só o `Deflate`.
- `LaunchSubScript` é no-op: downloads e threads não rodam.
- `GetTime` retorna 0; `GetScriptPath`/`GetUserPath` e afins retornam `""`.
- O `require` do wrapper devolve nil para `lcurl.safe`.

# Onde ele procura o `Settings.xml`

Em `/Settings.xml`, na raiz do sistema. Como `GetScriptPath()` e `GetRuntimePath()`
devolvem o mesmo `""`, o `main:Init` se considera portable e usa
`GetScriptPath().."/"` como pasta do usuário; `GetUserPath` nem é chamado, então
trocá-lo não protege nada. A leitura acontece dentro do próprio `Init`
(`ChangeUserPath` chama `LoadSettings` e `LoadSharedItems`): um stub posto depois do
`OnInit` chega tarde.

Como o PobAgent contorna cada uma: [runtime headless](../design/headless-runtime.md).

# Nos testes do PoB

- `.busted`: `directory="src"`, `lpath` com `../runtime/lua/?.lua`,
  `helper=HeadlessWrapper.lua`.
- Rodam na imagem docker `pathofbuilding-tests` (Alpine, LuaJIT da branch 2.1,
  `luautf8` 0.1.6 como único módulo C).
- Padrão de teste: `newBuild()`, `itemsTab:CreateDisplayItemFromRaw(texto)`,
  `itemsTab:AddDisplayItem()`, `runCallback("OnFrame")` e leitura de
  `build.calcsTab.mainOutput.Life` (`spec/System/TestAttacks_spec.lua`).
