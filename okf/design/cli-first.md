---
type: Decision
title: CLI com saída JSON primeiro, MCP depois
description: A v1 é uma CLI que o Claude chama pelo Bash; um servidor MCP pode vir depois como camada fina sobre o mesmo núcleo.
tags: [interface, cli]
timestamp: 2027-01-01T00:00:00Z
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

# Help

A referência de cada comando (campos do pedido, saída, padrões, limites, pegadinhas e erros) fica
só no `pob-agent <comando> --help`, escrito em `agent/help/`. Decisão do dono, 2026-12-30.

- **Por quê**: agentes chamam o `--help` antes de ler qualquer manual, e ele dava erro. Sem ele,
  iam ler o código e chutavam campos, como `min` no lugar de `value` em `requiredMods`.
- **Uma casa por fato**: o que vale para qualquer usuário fica no help; como atender o dono, no
  `AGENTS.md`, que pesa em toda sessão; o porquê das decisões, aqui.
- **Help completo, não um resumo com link**: ele só ocupa contexto quando é chamado, e um resumo
  pediria uma segunda leitura. Fica no código para mudar no mesmo PR, também pela esteira.
- **Texto puro**, em inglês: é a única exceção à saída em JSON, onde os exemplos de pedido sairiam
  cheios de escapes.
- **Escrito à mão**, com o `help_spec.lua` de guarda: falha se faltar comando, opção ou campo que a
  ferramenta aceita, ou se um exemplo não rodar. Gerar o texto das tabelas de validação deixaria
  as pegadinhas de fora.
- Não precisa do submodule. Um erro de uso ou de pedido termina com o `--help` a ler, e o de um
  campo desconhecido lista os que existem.

# Saída

- O stdout traz um único documento JSON; o log do PoB vai para o stderr.
- Erro: `{"error": {"code", "message"}}`. Saída 0 é sucesso, 1 erro e 2 uso
  errado; a 3 é divergência no `--check`, e o resto da saída continua sendo impresso.
- Um valor desconhecido (build, slot, stat, runa, gema, liga) dá um erro que lista os válidos: o
  agente se corrige sem outra consulta.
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
- **Argumentos**: `lua51-argparse`. A ajuda dele fica desligada: só lista os nomes dos
  argumentos, e a [nossa](#help) ocupa o lugar. O `stats` recusa `-` e `--`; o `mods` aceita os dois, para
  buscar um texto que começa com hífen (`pob-agent mods -- "-#"`); o `trade`, o `simulate`, o
  `anoints` e o `weights` aceitam `-` só no `--request`, para ler o pedido da entrada padrão; o `open` não aceita `-`.
- **XML**: o `xml` que o PoB traz. É o parser que vai ler o build de qualquer jeito,
  então a ferramenta e o PoB concordam sobre o que é um arquivo válido.

# Escolhas por comando

- **`mods`**: não roda o motor do PoB, só lê os dados, e completa as
  [lacunas da tabela dele](../pob/trade-pipeline.md). Os anoints têm as categorias dos itens que
  aceitam um: `Amulet` e, pelos itens Raven-Touched, `Chest`, `Gloves` e `Helmet`. Com `--category`,
  diz o afixo, a origem e os tiers de cada mod ([como](../pob/trade-pipeline.md#tiers-e-origem-de-um-mod)),
  para ninguém abrir os arquivos do PoB.
- **`trade`** ([padrões](trade-search-defaults.md), [restrições](defense-constraints.md)):
  - Um só erro do PoB ao avaliar um anúncio encerra a busca inteira, com `evaluation_failed`.
  - `rate_limited` sai depois de cinco 429 seguidos no mesmo pedido; o limite é nosso.
  - `url` e `found` são da última busca que tem algum anúncio da saída, então `fetched` pode ser
    maior que `found`. O `fetched` conta também os anúncios buscados depois da primeira leva.
  - Empate no ganho fica na ordem do site, e um ganho `"nan"` vai para o fim. A ordem não usa o
    preço.
  - `item` leva as [tags dos mods](../pob/trade-pipeline.md#avaliação-dos-anúncios), e a `url` do
    anúncio [abre só ele](../pob/trade-pipeline.md#link-de-um-anúncio).
  - Sem cotação, a busca não falha: faltam `prices` e `gainPer`, e `priceWarnings` diz o motivo.
  - No `--query-only`, só entram em `mods` os que couberam na query, e o peso mínimo dela é o da
    primeira busca.
- **`simulate`**: numa mudança, os mods saem, depois entram, e só então vêm qualidade, anoints e
  runas. Se um item cabe no slot só é conferido no fim, então a aljava pode vir antes do arco.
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
  - Uma gema concedida por um item, pela árvore ou pelo PoB é recusada, porque ele a refaz a cada
    cálculo.
- **`anoints`**: os candidatos são as passivas notáveis com receita que a árvore não alocou. O ganho
  deixa o Runic Ward de fora, como no `trade`, mas o pedido não tem `includeRunicWard`. Num item que
  aceita vários, cada candidato entra sozinho, no lugar de todos, para `changes` ser o do
  `simulate`. Ganhos iguais saem por nome.
- **`weights`**: o ganho é o do `simulate` com o `text` em `addMods`, e a perda, com ele em
  `removeMods`.
  - Há uma entrada por id de trade, no melhor tier e roll, então cada stat de um mod híbrido é
    julgado sozinho. Não se confere se cabe mais um prefixo ou sufixo.
  - O `text` leva as [tags](../pob/trade-pipeline.md#avaliação-dos-anúncios), para contar nas
    afinidades. O de uma corrupção é `{enchant}`, cujas tags o PoB não conta.
  - Os mods sem id no site faltam em `gains`.
  - `affix`, `origin` e `level` são os do tier do `text`. Quando mais de um mod dá o mesmo texto, ou a
    mesma linha com outras tags e ganho igual, valem os do mais fácil de conseguir: `normal` antes das
    outras origens, depois o menor nível.
  - Pesar `Ward` sem `includeRunicWard` é erro, porque tudo valeria 0 e pareceria um resultado.
- **`show`**: existe para ninguém abrir o `.xml`. O que os dados do PoB não dizem com certeza fica fora
  da saída, sem palpite ([de onde sai cada afixo](../pob/build-model.md#afixos-de-um-item)).
  - Os tiers são os que a base do item pode ter com os mesmos stats, o mesmo lado e a mesma origem. O
    texto pode mudar de um para outro, como "+1 Cooldown Use" e "+2 Cooldown Uses".
  - As armas dos conjuntos inativos entram com `inactive`, e o `--slot` as aceita. O `simulate`, o
    `trade`, o `weights` e o `anoints` continuam só com o conjunto ativo.
  - `build.mainSkill` é o mesmo do `stats`: o grupo principal não basta, porque a skill pode ser uma que um
    support dispara, como a Dark Consequences do Doedre's Undoing.
  - `config` só traz o que difere do padrão do próprio PoB (`GetDefaultState`). Cada grupo de
    modificadores personalizados é uma entrada, e o desligado leva `enabled: false`.
  - `passives` deixa de fora as passivas pequenas, menos a opção escolhida num notável, como a
    "Karui Artefacts" do Traditions of Combat: sem ela, o notável parece não dar nada.
  - O texto de cada passiva é montado no `passives.lua`, e não lido do tooltip do PoB, que roda a
    calculadora para cada uma e soma a linha de uma joia uma vez por stat. Os números são os
    [que o PoB conta](../pob/build-model.md#passivas), com o arredondamento dele.
- **`open`**: existe porque a `url` é longa, e copiada à mão ela quebra; por isso a saída também não
  a traz. O `name` é a primeira linha depois de `Rarity:`, então um raro mostra o nome dele, não a
  base. Um `xdg-open` que ainda roda depois de 5 s conta como aberto e continua sozinho, na própria
  sessão e com a saída descartada. Só abre endereços do trade, também depois de resolver `..`,
  porque o arquivo pode ter sido escrito por qualquer um.
- **`login`** ([fluxo](trade-auth.md)): a espera de 300 s é fixa. `expired` conta a partir de 60 s
  antes do fim, e a próxima busca renova a sessão sozinha. O `login` não devolve `login_required`,
  que é da busca.
