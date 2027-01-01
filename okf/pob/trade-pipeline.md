---
type: Reference
title: Pipeline de trade do PoB
description: Como o "Trade for these items" calcula os pesos, monta a query, conversa com o trade2 e avalia os anúncios, e o que um chamador headless precisa fornecer.
tags: [pob, trade]
timestamp: 2027-01-01T00:00:00Z
resource: pob/src/Classes/TradeQueryGenerator.lua
---

# Pesos

- Entrada pela GUI: botão "Find best" em `Classes/TradeQuery.lua`, que chama
  `tradeQueryGenerator:RequestQuery(...)`.
- Pesos padrão: FullDPS ×1 e TotalEHP ×0,5; qualquer stat de `data.powerStatList`
  pode entrar com `weightMult`.
- `GenerateModWeights`: para cada mod que pode aparecer na categoria do item, monta
  um item de teste com o valor médio do mod, calcula com a
  [calculadora de what-if](misc-calculator.md) (`repSlotName`/`repItem`) contra um
  item raro em branco da mesma base, e tira o peso como ganho ponderado por unidade
  do mod (`WeightedRatioOutputs`).

# Query

- `FinishQuery` monta: um grupo `weight` com mínimo de metade do score do item
  atual, um grupo `and` (mods obrigatórios), um grupo `not` (bloqueados), filtros de
  tipo, raridade, preço, nível, sockets de runa, mirrored e tipo de venda. Limite de
  complexidade de 200.
- O POST vai com `sort = {["statgroup.0"] = "desc"}`.

# Acoplamento com a UI

- `RequestQuery` é só popup e controles. O núcleo é
  `StartQuery(slot, options)`, que aceita argumentos simples
  ([contrato](../design/trade-search-defaults.md)).
- Ainda chama `main:OpenPopup`/`ClosePopup` e lê `self.tradeTypeIndex`; o
  construtor precisa de `queryTab.itemsTab`.
- Roda como corrotina que cede a cada 50 ms e é retomada por `main.onFrameFuncs`.

# Rede e autenticação

- Tudo por `launch:DownloadPage` (lcurl em `LaunchSubScript`), User-Agent
  `Path of Building/<versão>`.
- Endpoints: `POST api/trade2/search/[realm/]<liga>`,
  `GET api/trade2/fetch/<ids>?query=<id>` (lotes de 10; o PoB busca só 10),
  `api/trade2/data/leagues`, `api/trade2/data/static` e
  `web.poecdn.com/api/currency-exchange` para cotações.
- **Só OAuth Bearer**, escopo `account:trade` (`Classes/PoEAPI.lua`, PKCE, client
  id `pob`). Sem token, o PoB só monta um link (que precisa de `Deflate`).
- Limite de requisições: `TradeQueryRateLimiter.lua` lê `X-Rate-Limit-*` e
  `Retry-After`; em 429 faz backoff de `max(min(2^n, 60), retryAfter)`. A fila é
  processada em `onFrameFuncs`.
- `SearchWithQueryWeightAdjusted` refaz a busca subindo ou baixando o mínimo do peso
  quando vem resultado demais (10k) ou de menos (< 10). A ferramenta não a usa
  ([ajuste próprio](#peso-mínimo)).

O que a ferramenta contorna no `TradeQueryRequests.lua`, em `agent/src/trade_search.lua`:

- `FetchResults` nunca responde quando um anúncio já saiu do site (vem `null`). A
  ferramenta não a usa: pede os lotes ela mesma e completa a lista com os próximos ids.
- `FetchLeagues` não passa pelo limitador; o pedido das ligas entra na fila do PoB.

Limites conhecidos:

- O site devolve no máximo **50 ids por busca**, e o PoB não pede mais páginas. Com `limit`
  50, um anúncio que já saiu não tem substituto.
- O `total` para em **2000**, com `inexact: true`, e aí **faltam anúncios bons**: ao que
  parece, o site ordena pelo peso só os que guardou. Medido em 2026-12-27, joia comum no
  `Jewel 61419` do `curses`: com mínimo 0, o maior peso da lista foi 55,5, e havia joias de
  até 70,9 no mesmo preço. O PoB só sobe o mínimo a partir de 10 mil, então nunca o faz.
- Uma busca sem resultado leva 5 pedidos, com o peso mínimo caindo pela metade a cada um,
  e uns 10 s de espera pelo limitador.
- Um anúncio sem preço faz o parser do PoB falhar, e a busca toda termina em
  `invalid_response`. A query só pede compra instantânea, que deveria ter preço sempre.
  Nos 130 anúncios conferidos em 2026-12-26, todos tinham.

# Peso mínimo

A ferramenta ajusta o mínimo por conta própria (`agent/src/trade_search.lua`), para a lista
caber no que o site conta. O sinal de lista cortada é o `inexact`, nunca o número.

- **Início**: a soma das contribuições dos dois mods que mais contribuem na query, ou a
  metade do score do item atual, que é o mínimo do PoB, se for maior. Começar alto demais
  custa só uma busca.
- **Lista cortada**: sobe até a metade do caminho para o maior peso entre os 10 primeiros
  anúncios, o que custa um fetch. Se nenhum passa do mínimo, multiplica por 1,5.
- **Lista completa com menos que o `limit`**: baixa pela metade. Quando já se conhece um
  mínimo que corta e outro que traz de menos, vai para o meio dos dois.
- **No máximo 5 buscas** por comando. Se acabam, a saída junta o que elas acharam, sem
  repetir: primeiro as completas, depois a cortada de maior mínimo. Das outras cortadas só
  entram os anúncios já baixados, para poupar fetches. `counts.complete` sai `false`.
- **Conferido no site** em 2026-12-27, na mesma joia: início em 60,8, uma busca só, 281
  anúncios e lista completa, com as joias que faltavam antes. Subir e baixar o mínimo só foi
  testado com respostas falsas.

# Link de um anúncio

O site aceita a query comprimida no lugar do id da busca, e o PoB usa isso no botão que abre
um item. O `pob-agent` monta a `url` de cada anúncio do mesmo jeito, sem pedido extra: a query
da busca que o achou, sem o grupo de pesos e com três coisas a mais. Vale para toda busca, com
pesos ou de um [único pelo nome](../design/trade-search-defaults.md).

- **Conta do vendedor**, em `trade_filters.account`.
- **Preço exato**, na moeda do anúncio, no lugar do teto de preço.
- **O que o item rolou**: um grupo `and` com o valor exato de cada mod implícito e explícito que
  rolou (`agent/src/rolls.lua`). O valor é o que o site mostra, já com o catalisador, e o sinal segue
  o texto do site: "30% increased" é -30 num stat que ele escreve como "reduced". O `shouldNegate` do
  `findTradeHash` erra esse sinal nas resistências do Morior Invictus, então a ferramenta não o usa.

Fica de fora o mod de valor incerto: o que divide o stat com outro do mesmo tipo (o site soma os
dois), o de linha com outro número fixo e o que o site diz ter faixa fixa, mesmo que varie, como o
dano de fogo do Fireflower (de 100 a 100, com itens de 139). Dois itens do vendedor com o mesmo preço
que só diferem num desses aparecem juntos. Se nenhum valor é certo, o link leva só a conta e o preço.

**Por que sem os pesos**: junto com a conta do vendedor, eles passam da complexidade que o site aceita,
com o erro 400 `Query is too complex`. Em 2026-12-30, aconteceu com 2 anéis (26 pesos), 2 Heart of the
Well (11) e um corte para 8 pesos; com 1 peso, passou. O dono abriu o link de um desses anéis e não
apareceu nada, com o anel ainda à venda. Um resultado de `trade` salvo antes disso guarda o link antigo:
refaça a busca.

**Conferido no site** em 2026-12-30, com a query montada à mão: só o anúncio em 3 de 3 anéis raros e em
9 de 11 únicos (Fireflower, Birthright Buckle, Zerphi's Genesis e Morior Invictus); os outros 2 já não
estavam à venda.

**Falta conferir** um item com mod fractured, desecrated ou crafted: a ferramenta o filtra pelo id
`explicit.stat_`, como os outros, e não se sabe se os 3 anéis tinham algum.

# O que o site responde (conferido em 2026-12-26)

- **Limites por conta**: busca `3:5:60` (3 pedidos em 5 s, ou 60 s de bloqueio) e fetch
  `6:4:10`. Há também limites por IP, com janelas de até 3 horas. O pedido das ligas não
  traz cabeçalho de limite.
- **Id da busca**: não é um código curto, e sim uns 800 a 1100 caracteres com a query
  comprimida (gzip em base64). Por isso a `url` da saída é longa.
- **Moedas dos preços**: além de `exalted`, `chaos` e `divine`, aparecem outras, como
  `perfect-chaos-orb` e `perfect-exalted-orb`.
- **Nomes das moedas**: `data/static`, grupo `Currency`. O PoB reconhece todos os nomes.
- **Cotações**: `currency-exchange/poe2/<hora>`, com a hora cheia anterior em segundos. O
  arquivo tem 4 MB e exatamente 5000 mercados, de todas as ligas; pode estar cortado, mas
  tem os pares entre exalted, chaos e divine da liga atual. Não pede token.
- **Conversão** (`PullCXData`): o PoB guarda cada moeda em divine, pela `lowest_ratio` do
  par com chaos ou com divine que tem o maior estoque. Uma moeda sem nenhum desses dois
  pares fica sem cotação.

As respostas gravadas estão em `agent/spec/fixtures/trade/`: ligas, busca e fetch de um
anel, de uma arma e de um anel corrompido, nomes das moedas e cotações. Vendedores,
personagens, whispers, abas e ids dos anúncios foram trocados, e saíram os cabeçalhos que
identificam o pedido. Os nomes das moedas só têm o grupo `Currency`, e as cotações, só os
mercados entre essas moedas em três ligas.

# Avaliação dos anúncios

- O JSON do fetch vira texto de item do PoB (`TradeQueryRequests.lua`), depois
  `FilterToSafeItems`, `NormaliseQuality` e cópia ou remoção de augment/anoint.
- A ferramenta não usa as duas funções do PoB que mudam o item; faz a mudança em
  `agent/src/adjustment.lua` e, nas runas, em `agent/src/runes.lua`
  ([regra](../design/trade-search-defaults.md)):
  - `NormaliseQuality` também muda sanctified e frascos, sobe para a qualidade padrão das
    opções do PoB, e na primeira chamada só troca a qualidade ausente por 0.
  - `CopyAnointsAndAugments` copia todos os encantamentos do item equipado, inclusive os de
    corrupção, e com `overwrite` apaga o anoint do anúncio se o equipado não tem nenhum. Nas
    runas, só copia as do equipado, e esvazia os sockets que sobram.
- A conversão ignora a qualidade de catalisador (`Quality (Cold Modifiers)`): o anel ou
  amuleto é avaliado pelos valores que estão no texto do site.
- **Tags dos mods**: a conversão descarta as tags, e joias como Pale Sovereign's Demand contam
  os itens equipados pelas tags dos mods. A ferramenta as escreve no texto
  (`agent/src/mod_tags.lua`), a partir da resposta do fetch que já recebeu:
  - Mod explícito, inclusive fractured, desecrated e crafted: o mod do PoB com o mesmo hash
    de stat e o mesmo nome de afixo. Se vários servem, decide o nível, que o site omite quando
    é 1; depois, o mod com mais stats presentes no item sob o mesmo nome; se ainda empatam, só
    entram as tags que todos têm.
  - Implícito: as tags que a base do PoB dá à linha com o mesmo hash.
  - Um mod de várias linhas leva as tags em cada uma, porque o PoB lê linha por linha.
    Encantamentos e runas não levam, e o PoB não os conta para as afinidades.
  - Mod explícito de um único: o site não manda o nome do afixo, então valem as tags que o PoB dá à
    linha daquele item com o mesmo hash. O hash da linha vem dos arquivos de mods do PoB, pelo texto
    sem os números. Se versões antigas do item dão outras tags ao mesmo stat, só entram as comuns; um
    mod que o PoB não lista no item fica sem tags. O PoB monta o texto de alguns únicos, como Heart
    of the Well, sem as tags: as deles vêm dos mods, e podem faltar rótulos internos. Conferido em
    anúncios reais de Fireflower e Heart of the Well.
- `GetResultEvaluation` calcula cada um com `calcFunc({repSlotName, repItem})` e
  devolve o ganho ponderado e o % por stat.
- Ordenações: StatValue, StatValue − 0,1·log10(preço em divine), preço, peso.

# Dados

- `Data/QueryMods.lua` e `Data/TradeSiteStats.lua` são gerados e versionados; se
  faltarem, `InitMods` os regenera baixando `api/trade2/data/stats` (precisa de
  `curl` síncrono, que não existe no headless).

# Lacunas do `QueryMods.lua` (0.28.1)

- **Escudos** (`Targe`, `TowerShield`, `CrestShield`, `Buckler`, `Shield`): só têm
  runas, nenhum mod explícito, implícito ou corrompido. Pedir a query de um buckler
  termina com `Could not generate search, found no mods to search for`.
- **`Quarterstaff`**: 13 mods explícitos (um arco tem 57), nenhum implícito nem
  corrompido.
- **Causa**: o `tradeCategoryNames` do `TradeQueryGenerator.lua` procura as bases por
  `Buckler`, `Targe` ou `Staff: Warstaff`, mas o `data.itemBaseLists` as guarda com o
  subtipo (`Buckler: Evasion`) e o quarterstaff agora tem tipo próprio. Sem achar a
  base, nenhum mod é dado como possível nela.
- Faltam também as runas que só vão em luvas, os implícitos das bases com uma linha
  `Grants Skill:`, as categorias de mods cujo texto não tem número e as de mods de
  frasco e charm que saem pelo peso padrão.
- O `mods` e o `trade` ([CLI](../design/cli-first.md)) completam tudo isso em memória, a
  partir dos arquivos de bases e de mods do PoB (`agent/src/mod_sources.lua`). No
  `trade`, o `ProcessMod` do PoB calcula as faixas de valor, e o peso de um mod que o
  PoB já listava não muda. Só que a query leva uns 32 mods, e os acrescentados podem
  tirar dela os que menos contribuem.
- **Mods que só vêm de essência**: o PoB só pesa os das essências Perfect, e a ferramenta não acrescenta os
  outros ao `trade`, como o critical damage da Essence of Hysteria em luvas. Num slot de arma vazio (`1HWeapon`),
  nem os das Perfect. Nos ganhos do `weights` não entra nenhum. O `mods` diz os do `Essence.lua`, menos os que
  o PoB não descreve: o da Essence of Delirium e o da Essence of the Abyss. O atributo em % da Perfect Essence
  of the Infinite sai como um mod só, "Strength, Dexterity or Intelligence", e os três ids do site ficam sem
  tier de essência.

# Tiers e origem de um mod

O `agent/src/mod_tiers.lua` monta os tiers do `mods --category`, e o `show` usa a mesma ordem. O que cada
campo quer dizer está no `pob-agent mods --help`.

- **Melhor primeiro**, pela média da faixa, e não pela melhor ponta: a ponta empata muito mais tiers (144
  pares contra 16, nos dados da 0.28.1) e põe (27-42)% acima de (33-38)%.
- O tier que tira do stat ("reduced", "less" ou sinal de menos) vem depois dos que somam. Se todos tiram,
  a maior redução é a primeira.
- **Bases de prêmio**, das corridas antigas, como o Golden Shield: só são citadas quando nenhuma outra base
  tem o tier. Se contassem, 49 tiers de tower shield listariam uns 40 nomes de base cada.
- **Genesis Tree** não tem origem própria. Os mods dela a que o PoB dá peso em anéis e cintos saem como
  `normal`; os sem peso ficam sem tiers, como os das runas que põem mods no item.
- **Essências sem afixo** (`EssenceDisplay*`, a Essence of Enhancement e a Essence of the Infinite): o
  hash delas não está na lista do site, então o mod sai sem `tradeId`.
- **Joias de raio**: o começo da linha, "Small Passive Skills in Radius also grant" ou "Notable...", não está
  nas linhas do mod, só no `tradeHashes`.

# Joias especiais

- O PoB busca quatro joias únicas pelo nome: a query leva `name` e `type`, e só tem
  `filters` quando o pedido acrescenta algum. O PoB mandaria uma tabela vazia, que sai em
  JSON como lista; a ferramenta a retira.
- **Peso dos passivos de um Megalomaniac**: o PoB soma cada passivo ao build com a joia
  atual ainda no soquete e compara com uma joia em branco, então a joia atual conta em todos
  os pesos. A ferramenta pesa cada passivo no lugar da joia (`agent/src/trade_query.lua`).
- **Avaliação de um Megalomaniac**: a janela do PoB soma os passivos ao build, mas os filtra
  por `node.recipes`, e o campo nos dados da árvore é `recipe`; por isso não acha ganho em
  nenhum. A ferramenta equipa a joia, e a calculadora aplica as linhas `Allocates`.
- O site aceita a query da Heart of the Well, com anúncios reais em 2026-12-30. Falta conferir as outras
  três, e como ele escreve os passivos de um Megalomaniac real. Os testes cobrem os dois jeitos
  prováveis, como encantamento e como mod explícito.

# Limites do gerador

- **Charms**: o `getTradeCategory` não devolve categoria para eles, então o PoB não os
  busca.
- **Flasks**: um mod de flask só ganha peso se o flask estiver ativo e o build usar a
  recuperação dele em algum stat. No `curses` nenhum ganha.
- **`includeCorrupted`** só decide se os mods de corrupção ganham peso. Itens corrompidos
  aparecem nos resultados nos dois casos. O `includeMirrored` desligado, sim, filtra os
  itens. Com `includeCorrupted: false`, a ferramenta põe o filtro que o PoB não escreve,
  `misc_filters.filters.corrupted = { option = "false" }`, no formato que o
  `CompareBuySimilar.lua` usa para `foulborn_item`. Conferido no trade2 em
  2026-12-26: exigindo um mod de corrupção num anel, 211 resultados sem o filtro e 0 com ele.
- **Runic Ward infla o TotalEHP**: no `curses`, +35 no amuleto leva o TotalEHP de 15.450
  para 45.185, contra 15.594 com +35 de vida. O mod vira o de maior peso em `Weapon 1` e
  `Amulet`. A causa é a simulação de golpes (`numberOfHitsToDie`, no `CalcDefence.lua`):
  enquanto sobra Runic Ward, o golpe que mataria deixa 1 de vida e gasta só uns 5 de Ward, e
  cada golpe desses conta inteiro. Na 0.28.1 a tabela
  do PoB só tem esses mods como implícitos e runas, nunca explícitos ou de corrupção.
- **O TotalEHP dá saltos**: ele pode subir e voltar a cair enquanto a vida só sobe. No
  `curses`, somar vida ao anel do `Ring 1` dá 15.497 com +12, 18.068 de +15 a +21 e 15.549
  com +24. Na mesma simulação, a vida que sobra do golpe fatal é um resto de ponto flutuante
  (1,1e-13) em vez de 0, e o PoB conta mais um golpe inteiro. Afeta o ganho ponderado e as
  [restrições](../design/defense-constraints.md) que usam o EHP. O max hit físico não saltou na mesma medição.
