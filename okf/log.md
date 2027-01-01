# 2027-01-01

- Os mesmos três pedidos da avaliação do [help](design/cli-first.md#help), em sessões novas: os comandos que
  leem os dados do PoB caíram de 8 para 1, com o mesmo número de chamadas. Do que sobrou saíram três ajustes:
  o `show` diz a skill principal, o `simulate` aceita lista vazia de mods, e o help do `trade` diz quais mods
  de essência entram nos pesos.
- Revisão das notas da esteira em todos os tickets, atrás do que não tinha chegado ao bundle:
  - O [link de um anúncio](pob/trade-pipeline.md#link-de-um-anúncio) é um só para toda busca, sem os
    pesos, desde 2026-12-30. O bundle ainda descrevia o link pelo peso, e o `WINDOWS.md`, o defeito dele.
  - O `mods` e o `weights` dizem o afixo, a origem e o nível dos mods, e o `mods`, também os
    [tiers](pob/trade-pipeline.md#tiers-e-origem-de-um-mod), desde 2026-12-31.
  - O [escopo](design/v1-scope.md) diz o que já veio depois da v1.
- `pob-agent stats` diz a versão do PoB que a ferramenta roda e a do portable do dono, e avisa quando
  diferem ([entrada do build](design/build-input.md#cuidado)).
- `pob-agent show` mostra também as opções da configuração que diferem do padrão do PoB, e os notáveis e
  keystones, com o que os concede e o conjunto de armas ([CLI](design/cli-first.md)). O que se aprendeu
  das [passivas](pob/build-model.md#passivas) está no modelo do build.
- O `pob-agent` roda também no Windows, sobre o PoB instalado ([decisão](design/windows.md)). Veio de um
  PR de fora, no espelho do GitHub. Conferido no Wine: os comandos sem rede dão o mesmo que no Linux. A
  revisão fechou outros nomes com que o Windows abre o `Settings.xml`, como `Settings.xml/.`.

# 2026-12-31

- `pob-agent show` mostra os itens equipados, com o afixo, a origem e o tier de cada mod, e os grupos de
  gemas, com o que cada gema faz ([CLI](design/cli-first.md)). Conferido nos três builds do dono e, para
  os tiers, em todos os afixos de todas as bases do PoB.

# 2026-12-30

- `pob-agent --help` passa a existir, geral e por comando, e vira a única casa da referência da CLI
  ([decisão](design/cli-first.md#help)). O manual do `AGENTS.md` fica só com o jeito de atender o
  dono, e saem do bundle as listas de campos e de códigos de erro.
- `pob-agent trade` busca um item único pelo nome, com `unique`
  ([pedido](design/trade-search-defaults.md)), do mais barato para o mais caro. O
  [link do anúncio](pob/trade-pipeline.md#link-de-um-anúncio) sem pesos filtra pelo que o item
  rolou, e os mods explícitos dos únicos ganham [tags](pob/trade-pipeline.md#avaliação-dos-anúncios).
  Conferido no site real. Ali apareceu um limite: o link de uma busca com pesos é recusado pela API.

# 2026-12-28

- `pob-agent anoints` ordena os anoints pelo que somam ao build e dá a receita de cada um
  ([CLI](design/cli-first.md)). O uso da [calculadora](pob/misc-calculator.md) sai do
  `evaluation.lua` para o `calculation.lua`, que o `trade` também usa. Conferido no `curses`: 12
  anoints, no amuleto equipado e em dois outros, deram o mesmo que o `simulate`, e o Burnout que o
  dono já usa é o melhor para dano.
- `pob-agent weights` diz quanto vale cada mod num slot: os que podem sair na base e os que o item
  já tem ([CLI](design/cli-first.md)). Conferido no `curses`: 56 ganhos e perdas, em 12 slots, deram
  o mesmo que o `simulate`.
- `pob-agent mods` acha os anoints, e `requiredMods` e `blockedMods` aceitam o id deles
  ([CLI](design/cli-first.md)). Com um anoint exigido, o anúncio
  [fica com o próprio](design/trade-search-defaults.md). Conferido no site real: os 10 anúncios de
  amuleto com Burnout exigido tinham o Burnout, e nenhum dos 10 com ele bloqueado tinha.

# 2026-12-27

- `strict` e `aggregate` deixam o Runic Ward fora da comparação, como o ganho ponderado, a
  menos que o pedido tenha `includeRunicWard: true`
  ([restrições](design/defense-constraints.md)).
- `pob-agent trade` busca joias: comuns, de raio e quatro únicas
  ([pedido](design/trade-search-defaults.md)). Contorna três defeitos do PoB, em
  [joias especiais](pob/trade-pipeline.md) e na [calculadora](pob/misc-calculator.md), onde
  fica também o limite ao trocar uma joia Timeless. Testado só com respostas falsas.
- O `AGENTS.md` ganha o manual de uso da CLI: papel do Claude, tradução do pedido, demora,
  orçamento e formato da resposta. Sem menção a defesa, a restrição padrão passa a ser `cap`
  ([restrições](design/defense-constraints.md)).
- O bundle dizia que parar em 2000 resultados não prejudica a busca. Prejudica: as melhores
  joias ficavam de fora. `pob-agent trade` passa a ajustar o
  [peso mínimo](pob/trade-pipeline.md#peso-mínimo) e a dizer em `counts.complete` se a lista
  veio completa. Conferido no site real.
- Cada anúncio do `pob-agent trade` tem uma `url` que
  [abre só ele](pob/trade-pipeline.md#link-de-um-anúncio), conferida no site real. Um soquete
  não alocado é recusado em qualquer aba em que o build foi salvo. O `lua51-zlib` vira
  dependência de todo comando ([runtime headless](design/headless-runtime.md)).
- `pob-agent open` abre no navegador um anúncio de uma busca salva, sem ninguém copiar o link
  ([CLI](design/cli-first.md)). O manual do `AGENTS.md` manda usá-lo na resposta. O
  `xdg-open` real respondeu sem erro; os testes usam um falso.
- O texto dos anúncios do `pob-agent trade` leva as
  [tags dos mods](pob/trade-pipeline.md#avaliação-dos-anúncios), e Pale Sovereign's Demand
  passa a contar o item à venda. Conferido no site real: em 10 anéis com resistência a caos, a
  avaliação ganhou o bônus que faltava. Os mods explícitos de um único continuam sem tags.
- Os testes rodam em paralelo sobre um PoB que fica carregado, em uns 105 s em vez de 580 s
  ([esteira](workflow/esteira.md)). A ferramenta também ficou mais rápida: só monta os itens
  únicos que o build usa ([runtime headless](design/headless-runtime.md)) e só procura os mods
  da categoria do slot.
- `pob-agent trade` avalia o anúncio com as [runas](design/trade-search-defaults.md) que o dono
  poria nele, as comuns ou as do item equipado, e o campo `runes` do pedido troca isso. Conferido
  no site real, com `cap` no `curses`: nos capacetes, passam 2 de 50 anúncios, e nenhum sem as
  runas; nos corpos, 11 de 50, 10 deles por causa delas. Dez anúncios equipados em cópias do build
  deram os mesmos stats.
- `pob-agent simulate` muda vários itens do build juntos e diz o que muda nos stats
  ([CLI](design/cli-first.md)), sem a [calculadora](pob/misc-calculator.md) do PoB. O manual do
  `AGENTS.md` passa a usá-lo no lugar das cópias do build à mão. Conferido no `curses`: 10
  anúncios de buscas reais deram o mesmo que o `trade`, e 4 pares de itens e 7 slots vazios, o
  mesmo que o `stats` numa cópia.
- O `simulate` muda também as gemas do build: nível, qualidade, ligada ou não. Conferido no
  `curses`: desligar cada uma das 25 gemas próprias e mudar nível e qualidade de 5 deu o mesmo
  que o `stats` numa cópia.

# 2026-12-26

- O PoB passa para a 0.28.1, que não tem tag no upstream
  ([layout do repositório](design/repository-layout.md)). O build principal do dono
  agora é o `curses` ([entrada do build](design/build-input.md)), que também vira a
  fixture de [paridade](workflow/parity-check.md).
- `pob-agent mods` acha o id de trade de um mod, e os argumentos passam a ser lidos
  pelo `lua51-argparse` ([CLI](design/cli-first.md)). O `QueryMods.lua` do PoB não tem
  os mods de escudos e quase nenhum de quarterstaff; causa e alcance em
  [pipeline de trade](pob/trade-pipeline.md).
- `pob-agent trade --query-only` imprime a query ponderada de um slot, também para
  escudos e quarterstaff ([CLI](design/cli-first.md)). O dono decidiu os
  [padrões](design/trade-search-defaults.md) de corrompidos, mirrored e Runic Ward.
- `pob-agent login` entra no trade com a conta do dono e guarda a sessão
  ([login](design/trade-auth.md)). A rede passa a existir, só pelo `curl`
  ([runtime](design/headless-runtime.md)). Testado contra o site real no mesmo dia.
- Os padrões de corrompidos, mirrored e Runic Ward entram no código, com
  `includeRunicWard` no pedido ([padrões](design/trade-search-defaults.md)).
- O dono pediu preço e ganho por orb em exalted, chaos e divine, não só em divine
  ([saída da busca](design/trade-search-defaults.md)). Ainda não está no código.
- `pob-agent trade` busca no trade2 e lista os anúncios, ainda sem avaliar no build
  ([CLI](design/cli-first.md), [rede](design/headless-runtime.md)). Testado só com
  respostas falsas.
- Primeiras buscas reais, de anel e de arma no `curses`: funcionam sem mudar o código. O
  site devolve só 50 ids por busca e conta até 2000
  ([pipeline de trade](pob/trade-pipeline.md)). As respostas viraram fixtures protegidas.
- `pob-agent trade` avalia cada anúncio no build: ganho, stats que mudam e requisitos que
  deixam de ser atendidos ([CLI](design/cli-first.md),
  [calculadora](pob/misc-calculator.md)). O dono decidiu que o anúncio conta com o anoint
  atual e 20% de qualidade quando ainda aceita mudança
  ([saída da busca](design/trade-search-defaults.md)).
- Essa regra entra no código, e o campo `adjusted` diz o que mudou em cada anúncio
  ([CLI](design/cli-first.md)).
- Cada anúncio ganha o preço e o ganho por orb em exalted, chaos e divine, com as cotações
  do PoB ([CLI](design/cli-first.md), [rede](design/headless-runtime.md)). Testado só com
  as cotações gravadas.
- `constraints` passa a valer: `strict`, `cap` e `aggregate` descartam os anúncios que
  quebram a restrição, e a ferramenta busca outros da mesma busca
  ([restrições](design/defense-constraints.md), [CLI](design/cli-first.md)). Testado só com
  respostas falsas.
- Causas dos dois defeitos do TotalEHP achadas, o Runic Ward e os saltos
  ([pipeline de trade](pob/trade-pipeline.md)).

# 2026-12-20

- A CLI passa a usar `dkjson`, `lfs` e Penlight do pacman no lugar do encoder de JSON,
  dos bindings de libc e dos helpers de caminho escritos à mão, e o plano do
  `Inflate`/`Deflate` troca a FFI pelo `lua51-zlib`; o porquê de cada biblioteca está em
  [CLI primeiro](design/cli-first.md).
- `stats` acha o build por nome e recusa o que não é build de PoE2
  ([entrada do build](design/build-input.md)).
- A recusa de abrir `Settings.xml` passa a valer antes do boot do PoB, depois de um
  review do `agy` mostrar que o build da linha de comando escapava dela
  ([runtime](design/headless-runtime.md)).
- `stats --check` implementado. O PoB passa para `v0.27.0`, que levou as recompensas de
  quest do Config para a árvore; o efeito nos builds antigos está na
  [paridade](workflow/parity-check.md).

# 2026-12-19

- Bundle criado a partir da sessão de grilling que definiu a v1 (busca no trade com
  what-if, CLI em LuaJIT nativo, PoB como submodule fixado em `v0.26.0`). Fatos do
  PoB levantados no clone de upstream em `dev` `2e216b11f`.

- O PoB chega ao clone da run por uma gambiarra: cache só leitura em
  `/opt/pob-agent/pob/<sha>/` ligado pelo `.pipeline/setup`. Testes rodam pelo
  runner do `lua51-busted` no `luajit`.
- A paridade com a GUI passa a ser automática e entra nos testes da esteira: a GUI
  grava os próprios stats no XML. Boot medido e armadilha do XML inválido registrada.
- Aprendido na entrega do `pob-agent stats`: onde o PoB procura o `Settings.xml` em
  headless, de onde ler os stats com precisão total, os códigos de erro da CLI e por
  que o `10-tests` ignora um `busted` do repositório.
