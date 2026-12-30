---
type: Decision
title: CLI com saída JSON primeiro, MCP depois
description: A v1 é uma CLI que o Claude chama pelo Bash; um servidor MCP pode vir depois como camada fina sobre o mesmo núcleo.
tags: [interface, cli]
timestamp: 2026-12-28T00:00:00Z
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
  pedidos) e `query_failed` (erro dentro do gerador do PoB). Só da busca, sem
  `--query-only`: `login_required` (sem sessão, ou o site recusou renovar ou respondeu
  401), `network_failed`, `site_error` (o site respondeu com erro), `invalid_response`
  (resposta que não dá para entender), `rate_limited` (cinco 429 seguidos no mesmo pedido;
  o limite é nosso), `record_failed` (não deu para gravar as respostas) e
  `evaluation_failed` (erro do PoB ao avaliar um anúncio; um só encerra a busca inteira).
  Uma liga que não existe é `invalid_request`, e a mensagem lista as válidas. Uma runa que
  não existe ou não cabe no slot também, com a lista das que cabem.
- Códigos do `simulate`: `invalid_request` (a mensagem diz o lugar, como `changes[1].slot`),
  `request_unreadable`, os do build, os do `open` para a busca salva e `simulation_failed` (erro
  do PoB ao mudar o build).
- Códigos do `anoints`: os do `simulate`, com `anoints_failed` no lugar de `simulation_failed`.
- Códigos do `weights`: `invalid_request` (inclusive slot vazio, e peso em `Ward` sem
  `includeRunicWard`), `request_unreadable`, os do build, `pob_data_failed` e `weights_failed` (erro
  do PoB ao medir).
- Códigos do `open`: `usage`, `result_unreadable` (o arquivo não existe ou não dá para ler),
  `invalid_result` (não é a saída de uma busca, falta nome, vendedor ou preço no anúncio, ou
  o endereço não fica sob `https://www.pathofexile.com/trade2/`), `listing_not_found` (a
  mensagem diz quantos anúncios há) e `open_failed` (sem `xdg-open`, ou ele terminou com
  erro; a mensagem diz qual).
- Códigos do `mods`: `usage`, `pob_missing`, `unknown_category` (a mensagem lista as
  categorias) e `pob_data_failed` (um arquivo de dados do PoB não pôde ser lido).
- Códigos do `login`: `authorization_refused` (o site respondeu que não),
  `state_mismatch` (a volta do navegador não é deste login), `no_callback_port` (as três
  portas ocupadas, ou o sistema não dá um socket), `login_timeout`,
  `token_request_failed` (o site não deu o token), `token_not_stored` (não deu para
  gravar, ou outro `pob-agent` segura o lock), `no_home`, `no_random_source`,
  `pob_missing` e `pob_library_failed` (a biblioteca de SHA-256 do PoB não carregou).
  O `login` não devolve `login_required`, que é da busca.
- Ctrl-C no `login`: saída diferente de zero, `interrupted!` no stderr e nenhum JSON.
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
  buscar um texto que começa com hífen (`pob-agent mods -- "-#"`); o `trade`, o `simulate`, o
  `anoints` e o `weights` aceitam `-` só no `--request`, para ler o pedido da entrada padrão; o `open` não aceita `-`.
- **XML**: o `xml` que o PoB traz. É o parser que vai ler o build de qualquer jeito,
  então a ferramenta e o PoB concordam sobre o que é um arquivo válido.

# Comandos da v1

- `stats`: os stats de um build, os mesmos que a GUI grava no XML; com `--check`,
  confere a [paridade](../workflow/parity-check.md).
- `mods <texto> [--category <categoria>]`: acha o id de trade de um mod, para mods
  obrigatórios ou bloqueados. Todas as palavras do texto precisam aparecer no mod, em
  qualquer ordem. A saída é `{"mods": [{"tradeId", "text", "kind", "categories"}]}`,
  com `kind` igual a `explicit`, `implicit`, `rune`, `corrupted` ou `anoint`. As categorias
  `1HWeapon`, `2HWeapon`, `Shield` e `AnyJewel` incluem tudo o que as categorias
  contidas nelas têm. Não roda o motor do PoB, só lê os dados, e completa as
  [lacunas da tabela dele](../pob/trade-pipeline.md). Os anoints ("Allocates X") têm as
  categorias dos itens que aceitam um: `Amulet` e, pelos itens Raven-Touched, `Chest`,
  `Gloves` e `Helmet`. Mods que só uma essência corrompida põe no item aparecem sem essa
  categoria.
- `trade <build> --request <arquivo|->`: a busca ([padrões](trade-search-defaults.md),
  [restrições](defense-constraints.md)). A saída é `{"build", "slot", "league", "url",
  "counts", "listings", "fullDpsSource"}`: `url` abre a busca no site e `counts` tem `found`,
  `fetched`, `complete` e `dropped`, com os anúncios descartados por motivo: `unparsed` (o
  PoB não entende o item) e `wrongSlot` (não cabe no slot). `complete` é `false` quando foi
  preciso usar uma lista que o site cortou, e então podem faltar anúncios melhores
  ([peso mínimo](../pob/trade-pipeline.md#peso-mínimo)). Com
  [`unique`](trade-search-defaults.md), `complete` só é `true` se o site devolveu todos os anúncios
  que achou, e mesmo assim só os `limit` mais baratos são avaliados; `no_weighted_mods` não se
  aplica, e o `mods` do `--query-only` é uma lista vazia. `url` e `found` são da última busca
  que tem algum anúncio da saída, então `fetched` pode ser maior que `found`. Cada anúncio tem `item` (o texto do
  item, com as [tags dos mods](../pob/trade-pipeline.md#avaliação-dos-anúncios)), `price` (`amount` e `currency`, como anunciado), `seller`, `url`, que
  abre só esse anúncio ([como é montada](../pob/trade-pipeline.md#link-de-um-anúncio)), e a
  avaliação no build:
  - `gainPercent`: o ganho ponderado que a GUI mostra. Os anúncios saem do maior para o
    menor, com os negativos; empate fica na ordem do site, e um ganho `"nan"` vai para o
    fim.
  - `changes`: todo stat que muda, por menor que seja a diferença, como `{"kind", "stat",
    "before", "after"}`. O `kind` é o do `stats --check` (`player`, `minion` ou `fullDps`,
    este também com `skillPart` e `source`). Um valor que só existe de um lado falta no
    outro.
  - `unmet`: o que o build deixa de atender com o item, entre `Spirit`, `Strength`,
    `Dexterity` e `Intelligence`. Só aparece quando há algum, e o que já faltava antes da
    troca não conta.
  - `adjusted`: o que mudou no item antes de avaliar
    ([regra](trade-search-defaults.md)): `anoint`, a lista das passivas copiadas, e, com
    `before` e `after`, `quality`, `runes` (listas de nomes, sem os sockets vazios) e
    `sockets` (quantos são). Cada um só aparece se mudou, e o campo inteiro falta quando nada
    mudou. O texto em `item` continua sendo o do item à venda.
  - `withoutRunes`: só quando as runas ou os sockets mudaram. Traz o `gainPercent` com os que
    o item tem à venda (anoint e qualidade continuam ajustados) e, com `constraints`,
    `keepsConstraint`, que diz se assim ele mantém a restrição.
  - `prices` e `gainPer`: o preço e o `gainPercent` dividido por ele, cada um com as chaves
    `exalted`, `chaos` e `divine`, sem arredondar. Falta só a chave da moeda sem cotação, e
    faltam os dois campos quando a moeda do anúncio não tem cotação ou quando as cotações
    não puderam ser baixadas. A busca não falha por isso: o `priceWarnings`, uma lista de
    textos ao lado de `listings`, diz o motivo e só aparece quando algo não foi convertido.
    A ordem dos anúncios não usa o preço.

  Com [`constraints`](defense-constraints.md), `counts.dropped` tem mais dois motivos:
  `constraint` (quebra a restrição) e `overLimit` (passou, mas sobrou do `limit`; saem os de
  maior ganho). O `counts.fetched` conta também os anúncios buscados depois da primeira
  leva. O `searchWarnings`, uma lista de textos ao lado de `listings`, só aparece quando os
  anúncios da busca acabam antes do `limit`. Sem `constraints`, nada disso aparece.

  Com `--query-only`, imprime a query sem usar a rede nem o login: `{"build", "slot",
  "query", "mods", "statWeights", "fullDpsSource"}`. O peso mínimo da query é o da primeira
  busca. Cada item de `mods` tem `tradeId`, `text`, `weight` e
  `contribution`, em ordem de contribuição, e só entram os que couberam na query.
  `fullDpsSource` (`fullDps` ou `mainSkill`) aparece quando o FullDPS entra nos pesos:
  sem skill marcada no Full DPS, o PoB pesa o dano da skill principal. `limit` e
  `league` são validados, mas não têm efeito neste modo.
- `simulate <build> --request <arquivo|->`: faz uma lista de mudanças nos itens e nas gemas,
  todas juntas, e diz o que muda. O pedido é `{"changes": [...]}`, e cada mudança tem `slot` e pelo menos um
  entre `item`, `listing` (`result` e `position`), `empty`, `runes`, `quality`, `anoints`,
  `addMods` e `removeMods`. `item`, `listing` e `empty` se excluem. O caminho em `result` é
  relativo à pasta atual, não ao pedido. Numa mudança, os mods saem, depois entram, e só então
  vêm qualidade, anoints e runas. Se um item cabe no slot só é conferido no fim, então a aljava
  pode vir antes do arco.

  A saída é `{"build", "changes", "unmet", "applied", "warnings"}`, com `changes` e `unmet` como
  nos anúncios do `trade`. Cada entrada de `applied` tem `slot`, `item` (o nome depois da
  mudança), `replaced`, `listing` (`seller` e `price`), `addedMods`, `removedMods` e, com `before`
  e `after`, o que mudou entre `quality`, `runes`, `sockets` e `anoints`. `unmet` e `warnings`
  faltam quando vazios.
  - **Aviso ou erro**: vira `warnings` o que o PoB calcula, mas o dono precisa saber: item
    corrompido, espelhado ou santificado mudado, anoint sem receita, runa presa ao socket que
    ficou, item que deixa de contar (escudo ao lado de um arco, charm acima do limite do cinto,
    joia acima do "Limited to") e linha de um item novo que o PoB não entende. É erro o que não
    dá para fazer, como um `addMods` que o PoB não entende ou um `removeMods` que casa com
    nenhuma linha ou com mais de uma.
  - A linha não entendida num `item` ou `listing` é aviso, embora o ticket pedisse erro: itens
    reais têm linhas assim, 6 dos 18 do `curses` e 259 dos 507 únicos do PoB.
  - Ficam sem aviso um flask em slot inativo e os charms com um item que tem "Charms cannot be
    Used".
  - Um `listing` recebe o que o `adjusted` diz, qualquer que seja o build; as runas não são
    escolhidas de novo.
  - **Gemas**: a mudança tem `gem` no lugar de `slot`, e pelo menos um entre `level`, `quality` e
    `enabled`. `in` nomeia outra gema do mesmo grupo, para escolher entre gemas de mesmo nome. A
    entrada em `applied` tem `gem` e sempre os três valores com `before` e `after`, mesmo iguais.
    São `invalid_request`: gema que o build não tem (a mensagem lista as que tem), gema em mais de
    um grupo ou repetida no mesmo, nível que a gema não tem e gema concedida por um item, pela
    árvore ou pelo PoB, que a refaz a cada cálculo. Uma gema num grupo desligado, ou que o PoB
    não conhece, dá um aviso de que não conta.
- `anoints <build> [--request <arquivo|->]`: ordena os anoints do item de um slot pelo que somam
  ao build. O pedido é opcional e aceita `slot` (padrão `Amulet`), `statWeights`, `constraints` e
  `limit` (padrão 10, de 1 a 50), com o sentido e os padrões do `trade`, e `item` ou `listing`, como
  no `simulate`, para ordenar noutro item. Aí o ganho inclui a troca do item.

  A saída é `{"build", "slot", "anoints", "warnings"}`. Cada anoint tem `name`, `recipe` (as três
  emoções), `stats` (o texto da passiva), `gainPercent` e `changes`, iguais aos do `simulate` com
  aquele anoint. Ganhos iguais saem por nome. `warnings` falta quando vazio.
  - Os candidatos são as passivas notáveis com receita que a árvore não alocou. O anoint atual é um
    deles, com ganho 0 no item equipado. Com `constraints`, sai da lista o que não a cumpre.
  - O ganho deixa o Runic Ward de fora, como no `trade`, mas o pedido não tem `includeRunicWard`.
  - É `invalid_request` um slot vazio ou com item que não aceita anoint. Item corrompido, espelhado
    ou santificado é ordenado mesmo assim, com aviso.
  - Num item que aceita vários anoints, cada candidato entra sozinho, no lugar de todos, para
    `changes` ser o do `simulate`. Um aviso diz quais ficaram de fora.
- `weights <build> <slot> [--request <arquivo|->]`: diz quanto vale cada mod no item equipado. O
  pedido é opcional e aceita `statWeights` e `includeRunicWard`, com os padrões do `trade`, e `limit`
  (padrão 20, sem máximo), que só corta `gains`.

  A saída é `{"build", "slot", "gains", "equipped"}`. `gains` tem `text`, `tradeId`, `kind`
  (`explicit` ou `corrupted`) e `gainPercent`, do maior para o menor, só acima de 0. `equipped` tem
  `text` e `lossPercent`, com 0 para o que não vale nada e negativo para o que atrapalha. O ganho é
  o do `simulate` com o `text` em `addMods`, e a perda, com ele em `removeMods`.
  - Há uma entrada por id de trade, no melhor tier e roll, então cada stat de um mod híbrido é
    julgado sozinho. O mod é somado ao item como está: não se confere se ele já o tem, nem se cabe
    mais um prefixo ou sufixo.
  - O `text` leva as [tags](../pob/trade-pipeline.md#avaliação-dos-anúncios), para contar nas
    afinidades. O de uma corrupção é `{enchant}`, cujas tags o PoB não conta.
  - `equipped` tem os implícitos e explícitos, não anoint, encantamento nem runa.
  - Não há aviso do que o PoB não entende: num mod da base, ele falta em `gains`; num do item, fica
    com 0. Os mods sem id no site também faltam.
  - Pesar `Ward` sem `includeRunicWard` é erro, porque tudo valeria 0 e pareceria um resultado.
- `open <saída> <posição>`: abre no navegador, pelo `xdg-open`, um anúncio da saída salva de
  um `trade`; a posição 1 é o primeiro de `listings`. Existe porque a `url` é longa, e copiada
  à mão ela quebra; por isso a saída também não a traz: `{"opened": {"position", "name",
  "price", "seller"}}`. O `name` é a primeira linha depois de `Rarity:`, então um raro mostra
  o nome dele, não a base. Não precisa do submodule, de sessão nem de rede. Espera no máximo
  5 s: um `xdg-open` que ainda roda conta como aberto e continua sozinho, na própria sessão e
  com a saída descartada. Só abre endereços do trade, também depois de resolver `..`, porque
  o arquivo pode ter sido escrito por qualquer um.
- `login [--status]`: o fluxo OAuth ([login](trade-auth.md)). Escreve no stderr o
  endereço para abrir e espera o navegador por 300 s, valor fixo. A saída é `{"session",
  "expiresAt"}`, com `session` igual a `valid`, `expired` ou `none`; com `none` não há
  `expiresAt`. O `--status` só lê a sessão guardada, sem rede, e sai com 0 nos três
  casos. `expired` conta a partir de 60 s antes do fim, e a próxima busca renova a sessão
  sozinha.
