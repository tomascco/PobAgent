---
type: Decision
title: LuaJIT nativo carregando o PoB headless
description: A ferramenta roda o motor do PoB em LuaJIT nativo no Linux, sem Wine, e resolve as lacunas do headless no próprio loader.
tags: [runtime, lua, pob]
timestamp: 2026-12-27T00:00:00Z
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
  `Settings.xml` e qualquer modo de escrita. A única exceção de escrita é o
  `guard.open_for_writing(path, mode)`, para os arquivos da própria ferramenta (o token,
  o lock e o pipe do `curl`), que também recusa `Settings.xml`. Esta segunda fica em `guard.lua`, não no
  loader, e vale desde o início do processo: o build da linha de comando é lido antes
  do boot, e também poderia ser um `Settings.xml`.
- **Linha de comando**: o PoB vê um `arg` vazio. Ele leria o primeiro argumento como
  link de build para importar.

O `mods` não precisa do motor: o `loader.data` lê só os arquivos de `pob/src/Data`
pedidos, sem boot, com as mesmas proteções (a linha `#@`, o `print` no stderr e a
leitura pelo `io.open` vigiado). O `loader.library` carrega do mesmo jeito uma
biblioteca de `pob/runtime/lua`, como o `sha2` do login.

# Rede

Toda a rede passa pelo `http.lua`, que roda o `curl` como subprocesso. O
`http.downloader(user_agent)` devolve uma função que recebe o endereço e os parâmetros do
`launch:DownloadPage` do PoB e, em vez de chamar um callback, retorna o que o callback
receberia.

- Um pedido com cabeçalho ou corpo só vai para `https://www.pathofexile.com/`, porque é
  neles que o token viaja. Sem nenhum dos dois, vai para qualquer endereço `https`.
- Ao contrário do PoB, não segue redirecionamentos: um deles poderia levar o token a
  outro site.
- O User-Agent é o do PoB, com a versão lida de `pob/manifest.xml`. No cache do PoB que a
  esteira usa esse arquivo não existe, e a versão vira `?`, como no `Launch.lua`.

Dois módulos de apoio: `shell.lua` roda um script curto de shell e devolve a saída ou o
motivo da falha, e `finally.lua` roda uma limpeza mesmo quando a ação falha ou leva
Ctrl-C.

O `launch:DownloadPage` do PoB usa lcurl dentro de `LaunchSubScript`, que é no-op no
headless. Na busca, o `trade_search.lua` troca essa função e põe o token em
`main.api.authToken` só enquanto o PoB despacha um pedido da fila, e desfaz os dois em
seguida. Ele envia um pedido por vez pelo `http.downloader`, espera o que o limitador do
PoB manda e avisa a espera no stderr ([pipeline de trade](../pob/trade-pipeline.md)).

As cotações vêm depois da avaliação, e só se houver anúncio. O `exchange.lua` roda o
`PullCXData` do PoB com a mesma troca do `launch:DownloadPage`, sem token e, como no PoB,
sem passar pelo limitador: um 429 ali não é repetido, e os anúncios saem sem os preços
convertidos. Não há cache entre execuções: cada busca baixa de novo os 4 MB de cotações.

Com `POB_AGENT_RECORD_DIR`, a busca grava cada resposta nessa pasta, para virar fixture:
`NNN-leagues.http`, `NNN-search.http`, `NNN-fetch.http`, `NNN-currency-names.http` e
`NNN-exchange-rates.http`, numerados depois dos que já
existem, com a linha de status, os cabeçalhos e o corpo. O valor de `Set-Cookie` e
qualquer repetição do token são apagados. Os pedidos do login e da renovação nunca são
gravados.

# Motor do PoB na busca

- **`Deflate`**: retorna `""` no stub. O loader o implementa com o `lua51-zlib`, porque o
  [link de um anúncio](../pob/trade-pipeline.md#link-de-um-anúncio) leva a query comprimida.
  O `Inflate` continua no stub: nada na busca precisa dele.
- **Soquetes não alocados**: o PoB só os marca ao desenhar a aba Items. Num build salvo em
  outra aba, todos passavam por alocados. O loader chama `ItemsTab:UpdateSockets` depois de
  carregar cada build.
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
- `lua51-socket`, para o login: a volta do navegador, as esperas e o base64. Todo comando
  precisa dele, porque a CLI carrega os módulos do login ao começar.
- `lua51-zlib`, para o `Deflate` do PoB. Todo comando precisa dele, porque o loader o
  carrega ao começar.
- `curl`, para a [rede](#rede).
- `xdg-utils`, só para o `open`, que chama o `xdg-open`. O `setsid` (`util-linux`) e o
  `timeout` e o `head` (`coreutils`), que ele também usa, já vêm no sistema.
- `openssl`, só nos testes, que conferem o desafio do PKCE com ele.
- `busted` e `luacheck`, para os [guardrails](../workflow/esteira.md).

# Custo

O boot carrega ~40 módulos de dados, o `ModCache.lua` (1,7 MB) e a árvore passiva
via `loadstring`. Cada recálculo roda `buildOutput` duas vezes (MAIN e CALCS), mais
uma para a calculadora de what-if. Medido em
2026-12-19: boot de ~1,5 s e ~0,25 s para carregar um build.

2026-12-27: no primeiro quadro, o PoB montava os 507 itens únicos e os raros das listas dele,
mais de um terço do tempo de um `stats`. O loader monta cada único só quando o PoB o procura
pelo nome, o que ele faz para saber o nível exigido por um único equipado, e nunca os raros, que
só o navegador de itens da GUI usa. Os 507 saem iguais aos da lista completa. O `stats` passou
de 1,9 s para 1,1 s de CPU.

Manter o PoB aberto entre os comandos do dono foi avaliado e adiado: pouparia cerca de 1 s por
comando, contra o trabalho de cuidar de um processo que fica no ar, com código antigo depois
de um merge. Volta à mesa com um servidor MCP ou com um limitador de pedidos comum a todos.
