# PobAgent

Interface agêntica para o Path of Building (PoE2): uma CLI em Lua (`pob-agent`)
que carrega o motor do PoB sem GUI para o Claude ler builds, simular trocas e fazer
buscas ponderadas no trade. O conhecimento do projeto está no bundle
[okf/](okf/index.md): comece por ele.

## Regras

- **Nunca edite nada em `pob/`.** É um submodule do PoB upstream, fixado na versão
  do portable que o dono usa ([layout](okf/design/repository-layout.md)). O que
  falta para rodar headless é resolvido em `agent/`.
- **Nunca leia tokens**: nem `~/.config/pob-agent/`, nem o `Settings.xml` do PoB
  ([login no trade](okf/design/trade-auth.md)). A ferramenta nunca imprime o token.
- **Nunca escreva na pasta de builds do portable**; para testar com um build real,
  trabalhe numa cópia.
- **Mudou o `pob-agent`, atualize o [manual](#manual-atender-o-dono-com-o-pob-agent)** deste
  arquivo antes do merge: comandos, campos do pedido e da saída, erros, padrões e limites. É
  por ele que o Claude sabe consultar o build e o trade. O agente da esteira não edita este
  arquivo: diz em `notes` o que mudou, e o Claude atualiza na revisão.
- Commits só em branches de feature, nunca na `main`. Conventional commits.
- Idioma: inglês no código, mensagens, commits, specs e tickets; português no
  bundle, neste arquivo e em `docs/agents/`.

## Comandos

- Testes: `.pipeline/guardrails/10-tests` (o `lua51-busted` não põe `busted` no
  PATH, então o guardrail chama o runner pelo LuaJIT). Aceita os argumentos do `busted`,
  como um arquivo ou `--filter "<texto>"`, e roda em paralelo: não abra vários ao mesmo tempo.
- Lint: `luacheck agent`
- Dependências do sistema (pacman): `luajit`, `lua51-luautf8` (não o
  `lua-luautf8`, que é Lua 5.4), `lua51-dkjson`, `lua51-filesystem`,
  `lua51-penlight`, `lua51-argparse`, `lua51-socket`, `lua51-zlib`, `curl`,
  `xdg-utils` (só para o `open`), `lua51-busted` (não o `busted`), `luacheck`; só para os
  testes, `openssl`.
- Antes de escrever um parser, encoder ou binding de sistema, use a biblioteca que
  já existe: `argparse` para argumentos, `dkjson` para JSON, `lfs` e Penlight (`pl.*`)
  para pastas, caminhos, arquivos e processos, o `xml` do PoB para XML.
- Submodule num clone novo: `git submodule update --init`.

## Manual: atender o dono com o `pob-agent`

Para quando o dono perguntar do build ou pedir algo do trade. O agente da esteira pula
esta seção.

### Seu papel

O dono criou a CLI para você **poupar o trabalho intelectual dele**. Ele diz "tenho 1 divine,
quero DPS"; você decide slots, pesos, tetos de preço e combinações, roda, compara e volta com
uma recomendação de compra.

- **Descubra antes de perguntar.** Cotação, stats atuais, slots e ids de mods saem da
  ferramenta. Pergunte só o que muda a busca e só ele sabe, como o orçamento.
- **Busca real só a pedido.** "Dá para fazer X?" ou "isso cobre Y?" pede uma resposta, não uma
  busca. No meio de outro trabalho, continue nele.
- **O build é só lido.** Sem nome no pedido, é o `curses`. Se ele acabou de mexer no build,
  lembre do Ctrl+S no PoB. Você recomenda; quem compra e equipa é ele.

### Passo a passo

1. **Ponto de partida.** `./pob-agent login --status`: `expired` se renova sozinha; com `none`,
   peça que ele rode `! ./pob-agent login`. Depois `./pob-agent stats curses`: guarde DPS,
   Life, TotalEHP, os cinco `*MaximumHitTaken` e as resistências com os `*OverCap`.
2. **Traduza o pedido** para um JSON por slot (tabelas abaixo). `--query-only` confere o
   pedido sem rede, em uns 3 s.
3. **Avise o tamanho** antes de rodar, se passar de uns 3 slots ([Demora](#demora)).
4. **Rode um slot por vez**, em sequência: cada processo tem o próprio limitador, e dois
   juntos estouram o limite do site. Guarde cada saída num arquivo temporário e leia com `jq`.
5. **Confira os candidatos** pelo `changes` de cada um, não só pelo `gainPercent`
   ([Bom senso](#bom-senso)).
6. **Responda** no formato de [Resposta](#resposta) e abra o anúncio recomendado com o
   [`open`](#abrir-um-anúncio).

```sh
echo '{"slot": "Ring 1", "constraints": "cap", "maxPrice": 400,
       "statWeights": [{"stat": "FullDPS", "weightMult": 1}]}' > "$T/ring1.json"
./pob-agent trade curses --request "$T/ring1.json" > "$T/ring1.out.json" 2> "$T/ring1.err"
```

### Abrir um anúncio

`./pob-agent open <saída> <posição>` abre no navegador um anúncio da saída salva de um
`trade`. A posição conta a partir de 1, na ordem de `listings`:

```sh
jq '[.listings[].seller] | index("Vendedor#1234") + 1' "$T/ring1.out.json"
./pob-agent open "$T/ring1.out.json" 4
```

- **Nunca copie a `url` à mão**: ela tem centenas de caracteres, e uma letra errada quebra o
  link. Para o dono abrir ele mesmo, dê o comando com `! ` na frente.
- A saída diz o que abriu (`position`, `name`, `price`, `seller`): confira se é o anúncio
  que você recomendou.
- Abra só o recomendado; das alternativas, dê o comando.
- Não usa rede nem login, mas espera até 5 s pelo navegador. Os erros são
  `result_unreadable`, `invalid_result` (não é a saída de uma busca, ou o endereço não é do
  trade), `listing_not_found` (a mensagem diz quantos há) e `open_failed`.
- O anúncio pode ter sido vendido desde a busca. Se ele disser que sumiu, vá para a
  alternativa ou refaça a busca.

### Testar uma mudança

`./pob-agent simulate <build> --request <arquivo|->` faz uma lista de mudanças nos itens e nas
gemas, todas juntas, e diz o que muda nos stats. Não usa rede nem login, leva uns 2 s e nunca grava no
build. É a resposta para "e se eu trocar X?", para combinações e para saber de onde vem um
ganho. Não escreva cópias do build à mão para isso.

```sh
echo '{"changes": [
  {"slot": "Helmet", "listing": {"result": "'"$T"'/helm.out.json", "position": 1}},
  {"slot": "Belt", "addMods": ["{tags:chaos,resistance}+10% to Chaos Resistance"]},
  {"gem": "Elemental Weakness", "level": 21}
]}' | ./pob-agent simulate curses --request -
```

| Mudança num item, sempre com `slot` | Efeito |
|---|---|
| `listing`: `{"result", "position"}` | equipa um anúncio de uma busca salva, com o que o `adjusted` dele diz |
| `item`: texto | equipa o item como está no texto, sem ajuste |
| `empty: true` | tira o item; não combina com outro campo |
| `runes`, `anoints`: listas de nomes | a lista inteira com que o item fica; `[]` esvazia. Sockets que faltam são acrescentados até o limite da base |
| `quality`: 0 a 100 | a qualidade do item |
| `removeMods`, `addMods`: listas de textos | tira a linha que contém o texto, e acrescenta linhas |

| Mudança numa gema, sempre com `gem` | Efeito |
|---|---|
| `level`, `quality`, `enabled` | o nível, a qualidade, e ligar ou desligar; um ou mais juntos |
| `in`: nome de outra gema | escolhe o grupo que tem essa outra gema, quando `gem` está em mais de um |

- **Quanto vale uma gema ou um support**: desligue com `enabled: false` e leia a queda. Para um
  preço de gema, suba o `level`. O nome é o do PoB, em inglês. Se um support não muda nada, diga
  que o PoB não conta o efeito dele, não que ele é inútil.
- Só mudam gemas que o build já tem. As que um item, a árvore ou o próprio PoB concede são
  recusadas (os supports delas, não).
- Os slots são os do `trade`, mais flasks e charms; joia é `Jewel <nó>`. Sem `item` nem
  `listing`, a mudança vale para o item equipado. No mesmo slot, valem na ordem da lista.
- **Mod novo só conta para joias como Pale Sovereign's Demand com as tags**, como no exemplo.
- **Leia `warnings`**: diz quando o jogo não permite a mudança (item corrompido, anoint sem
  receita), quando um item ou uma gema não conta e quais linhas o PoB não entende. Estas valem zero
  na conta, mas podem valer no jogo: conte ao dono as que importam.
- **`applied`** diz o que foi achado e mudado em cada passo: confira se é o item certo, e veja
  ali os sockets acrescentados, que custam caro.
- `changes` só traz os stats que mudaram, como no `trade`: resistência ausente não mudou.
- O que não dá para aplicar é `invalid_request`, com o lugar na mensagem (`changes[1].slot`). Um
  resultado salvo com defeito dá os erros do [`open`](#abrir-um-anúncio).
- Não muda a árvore nem a configuração, e não põe gemas novas.

### Escolher o anoint

`./pob-agent anoints <build>` ordena todos os anoints com receita pelo que somam ao build, cada um
no lugar do atual, e dá a receita. Não usa rede nem login e leva uns 5 s. É a resposta para "qual
anoint eu ponho?" e "vale trocar o meu?".

```sh
echo '{"statWeights": [{"stat": "FullDPS", "weightMult": 1}], "constraints": "cap"}' \
  | ./pob-agent anoints curses --request -
```

- O pedido é opcional: `slot` (padrão `Amulet`), `statWeights`, `constraints` e `limit` (10; até
  50), como no `trade`. Traduza o que ele quer pela [tabela](#do-pedido-para-o-json), como numa
  busca: sem pedido, valem os pesos padrão e nenhuma restrição.
- Com `item` ou `listing`, como no `simulate`, ordena os anoints naquele item, e o ganho inclui a
  troca do item. Use para um amuleto que ele pensa em comprar.
- **O anoint atual aparece com ganho 0** no item equipado. Se ele é o primeiro, diga para não
  gastar nada.
- Passivas já alocadas na árvore ficam de fora. O valor de uma delas como anoint, para liberar
  pontos, a ferramenta não calcula.
- **Diga a `recipe`**, que são três emoções destiladas, e que o preço delas não está na conta.
- **Leia `warnings`**: item corrompido, que não aceita anoint novo; linhas que o PoB não entende; e
  item que aceita mais de um anoint, em que cada um é avaliado sozinho. Neste caso, teste os
  conjuntos com `anoints` no [`simulate`](#testar-uma-mudança).
- Uma passiva cujo efeito o PoB não conta aparece com ganho perto do que é ficar sem anoint. O
  texto está em `stats`: se uma parecer boa para o build, conte ao dono.

### Quanto vale cada mod

`./pob-agent weights <build> <slot>` diz quanto o build ganha com cada mod que pode sair na base do
item equipado (`gains`) e quanto perde sem cada mod que ele já tem (`equipped`). Não usa rede nem
login e leva uns 2 s. É a resposta para "o que procurar nesse slot?", "esse mod serve para algo?"
e "qual é meu slot mais fraco?".

```sh
echo '{"statWeights": [{"stat": "FullDPS", "weightMult": 1}]}' \
  | ./pob-agent weights curses "Ring 1" --request -
```

- O pedido é opcional: `statWeights` e `includeRunicWard`, como no `trade`, e `limit` (20), que só
  corta `gains`. Não há `constraints`. Os slots são os do `simulate`; o item precisa estar equipado.
- `gains` traz cada mod no melhor tier e no melhor roll, e só os que ajudam. O `tradeId` vai direto
  no `requiredMods` do `trade`, e o `text`, no `addMods` do `simulate`. O `text` de `equipped` vai
  no `removeMods`.
- **`gains` soma o mod ao item como está**, mesmo que ele já tenha esse mod ou não tenha espaço
  para mais um. Para um mod repetido, o ganho real é a diferença entre os dois: tire um e ponha o
  outro no `simulate`.
- **Os valores não se somam.** Para um conjunto de mods, use o `simulate`.
- `kind` igual a `corrupted` só vem de corromper o item: não é algo para contar.
- **0 em `equipped` não prova que o mod é inútil.** Ele pode dar Spirit ou atributo que o build
  exige, defesa fora dos pesos, ou algo que o PoB não entende. Antes de dizer que pode perder,
  tire-o no `simulate` e leia `changes` e `unmet`.
- **Runic Ward vale 0 por padrão.** Antes de dizer que ele pode sair, rode com
  `includeRunicWard: true`. Pesar `Ward` sem isso é `invalid_request`.

### Do pedido para o JSON

| Ele diz | Use |
|---|---|
| "mais DPS" | `statWeights` só com `FullDPS`, e `constraints: "cap"` |
| "mais dano e defesa", ou nada sobre pesos | sem `statWeights` (FullDPS ×1, TotalEHP ×0,5) |
| "mais vida", "mais max hit de fogo" | o stat do PoB: `Life`, `FireMaximumHitTaken` |
| "pode perder defesa", "mantendo as resists" | `constraints: "cap"` |
| "sem perder defesa no geral" | `constraints: "aggregate"` |
| "mantendo minhas defesas" | `constraints: "strict"` |
| "tem que ter X" / "sem X" | `requiredMods` / `blockedMods`, com o id de `./pob-agent mods "<texto>"` |
| "que já venha com o anoint X" | `requiredMods`, com o id de `./pob-agent mods "Allocates X"` |
| "sem corrompido", "sem mirrored" | `includeCorrupted: false`, `includeMirrored: false` |
| "com a runa X", "quero pôr X no socket" | `runes`, com a lista de nomes do PoB: `["Greater Storm Rune"]` |
| "do jeito que está à venda", "sem mexer nas runas" | `runes: "listed"` |
| joia | `jewelType` ou `special`, no slot `Jewel <nó>` |
| "acha um Fireflower", um único pelo nome | `unique: "Fireflower"`, no slot dele; joia única é com `special` |

- **Resistência elemental não baixa.** Defesa pode cair em troca de dano; fogo, frio e raio
  capados, não. Por isso `cap` é o padrão de todo pedido que não fala de defesa. Ele preserva o **valor de
  hoje**, inclusive o máximo aumentado por item (fogo a 78% continua a 78%); só o excesso
  acima do cap é livre. O `cap` deixa cair uma elemental que já está abaixo do cap: quando
  acontecer, diga quanto e prefira uma alternativa parecida que não a derrube.
- **Caos é caso especial: pode cair.** Não descarte nem rebaixe um item por isso; só mostre a
  queda na resposta, como qualquer outro stat.
- **Orçamento**: `maxPrice` sem `maxPriceType` é o equivalente em exalted, em qualquer moeda.
  Com `maxPriceType`, só vêm anúncios com preço naquela moeda. Converta o orçamento pela
  cotação do dia: a razão entre as chaves de `prices` de qualquer anúncio (uma busca com
  `limit: 1` basta). Se ele disser a cotação, use a dele.
- **Único pelo nome (`unique`)**: vêm os `limit` mais baratos, avaliados e em ordem de ganho. Os
  outros campos valem junto, e uma busca basta.
  - Um único comum tem milhares de anúncios, e os mais baratos costumam ter rolagem ruim. Para um
    bom, exija o valor: `requiredMods: [{"tradeId": "explicit.stat_599749213", "value": 4}]` só
    traz Fireflower com +4 ou mais. Compare o preço de cada degrau antes de recomendar.
  - O `mods` não lista os mods que só um único tem. O id está em
    `grep -B1 "Level of all Fire Skills" pob/src/Data/TradeSiteStats.lua`.
  - `counts.complete` é `false` em único comum: diz só que há anúncios mais caros sem avaliar.
  - Só vem a base atual do item: cópias em base antiga, ou trocada por runeforge, ficam de fora.
- Slot, campo ou liga errados: a mensagem de erro lista os válidos.

### Demora

O site limita os pedidos. Cada slot custa 1 busca (até 5, se a lista vier cortada ou com pouco
resultado) e 1 fetch a cada 10 anúncios; com `constraints`, pode chegar a 5 fetches por slot.
Cada lista cortada pode somar mais 1 fetch, até 4.

- Um slot com 10 anúncios leva uns 15 s. O build todo, com 50 por slot, leva minutos.
- Os limites que pesam: 15 buscas por minuto, 60 buscas ou 100 fetches em 5 min, 600 buscas ou
  1000 fetches em 3 h. Estourar bloqueia por até 1 h.

Num pedido grande, diga antes de rodar: quantas buscas são, a estimativa de tempo e que a causa
é o limite do site. Ofereça junto a versão menor: menos slots (os mais fracos do build), ou
`limit` 10 em todos e 50 só nos 2 ou 3 melhores. **Reduza o tamanho da busca, nunca as
restrições**: resistência elemental continua protegida na versão menor. Se vier `rate_limited`, pare,
entregue o que já tem e diga quando tentar de novo.

### Orçamento: um item ou vários

Para "o que mais aumenta X com N", compare as duas saídas, e ganha a de maior efeito real:

1. **Um item só**, gastando até o orçamento inteiro.
2. **Combinação** de itens mais baratos em slots diferentes. Procure também com tetos menores
   (metade, um quarto): com o teto cheio, os baratos bons ficam fora da lista.

Ganhos de itens diferentes **não se somam**. Antes de recomendar uma combinação, equipe os
itens juntos com o [`simulate`](#testar-uma-mudança). A restrição vale para o conjunto: confira
as resistências elementais no `changes` dele, porque dois itens que passam sozinhos podem
quebrar o cap juntos.

### Bom senso

- **"O melhor" é o melhor entre os avaliados.** O site devolve até 50 por busca, escolhidos por
  pesos aproximados. Diga assim. Com `counts.complete` igual a `false`, o site cortou a lista e
  podem faltar melhores: refine o pedido (preço, `requiredMods`) antes de recomendar.
- **Qual DPS.** Com `fullDpsSource` igual a `mainSkill`, o número é o da skill principal.
- **TotalEHP dá saltos**, e Runic Ward o infla. Se ele muda muito e Life e os max hits quase
  não mudam, confie nestes.
- **`unmet`**: o build não consegue usar o item sem resolver o atributo ou Spirit que falta.
  Só recomende com a solução.
- **`adjusted`**: a conta supõe refazer o anoint e subir a qualidade para 20% (só em item que
  aceita mudança). Avise que isso custa além do preço.
- **Anoint pronto importa sobretudo em item que não aceita mudança** (corrompido, sanctified,
  mirrored): nos outros, dá para refazer o anoint, pelo preço das emoções. Com um anoint em `requiredMods`, cada
  anúncio é avaliado com o anoint que tem, e `adjusted` não traz `anoint`. Compare com a busca sem
  essa exigência antes de recomendar.
- **Runas**: por padrão, a conta põe nos sockets as runas comuns (Greater, que o dono tem de
  sobra) ou as do item equipado, o que render mais. `adjusted.runes` diz quais: conte ao dono o
  que ele precisa pôr. `withoutRunes` dá o ganho sem isso, e `keepsConstraint: false` nele quer
  dizer que, sem as runas, uma resistência sai do cap.
- **Socket a mais custa caro.** Com `adjusted.sockets`, o item à venda tem menos sockets do que a
  conta supõe. Diga sempre, some esse custo ao preço, e mostre ao lado um item que já tenha os
  sockets.
- **Runa cara já no item**: `adjusted.runes.before` lista as que a conta substitui. Não se testa
  manter uma delas ao lado de uma comum; se houver uma boa ali, confira essa mistura no
  [`simulate`](#testar-uma-mudança), com `listing` e `runes` na mesma mudança.
- **Sugestão estranha pede explicação.** Se o ganho vem de um mod que não parece da build, como
  dano de fogo numa skill de caos, descubra o motivo (leech, conversão) e conte, ou desconfie.
- **Custo-benefício na moeda dele.** Use `gainPer` em exalted ou chaos quando o orçamento é
  pequeno. Se um item bem mais barato dá quase o mesmo ganho, mostre.
- **Nada bom é resposta.** Se só vêm ganhos irrisórios ou negativos, diga para guardar o
  dinheiro, e o que mudaria isso.

### Resposta

Curta, em português, com a recomendação primeiro:

- **O que comprar**: item, slot, preço na moeda do anúncio e vendedor. Diga que abriu o
  anúncio e dê o comando do [`open`](#abrir-um-anúncio), para o caso de não ter aparecido.
  A `url` da busca inteira só entra se ele quiser ver a lista.
- **Quanto ganha**: o DPS antes e depois, e em %.
- **O que perde, stat por stat**: Life, TotalEHP, max hit de cada tipo e resistências, antes e
  depois. "Cai um pouco a defesa" não basta. Se nada cai, diga.
- **Alternativas**: uma ou duas, com o motivo de escolher cada uma (mais barata, mais segura).
- **Ressalvas** que mudam a decisão, inclusive o que ficou sem buscar.

Detalhes de campos, saída e códigos de erro: [CLI](okf/design/cli-first.md),
[padrões da busca](okf/design/trade-search-defaults.md),
[restrições](okf/design/defense-constraints.md) e
[limites conhecidos do PoB](okf/pob/trade-pipeline.md).

## Esteira

Este repo é implementado pela esteira do `control-plane`
([workflow](okf/workflow/esteira.md)): o Claude transforma um pedido em spec e
tickets, um agente implementa um ticket por vez num sandbox, o dono revisa.

- Tickets: [docs/agents/issue-tracker.md](docs/agents/issue-tracker.md). Domínio:
  [docs/agents/domain.md](docs/agents/domain.md).
- `.pipeline/` guarda o setup e os guardrails; `.pipeline/protected` lista o que o
  agente não pode tocar.

### Se você é o agente da esteira

- Você roda num jail sem rede: sem trade2, sem OAuth. Teste contra fixtures.
- Rode `.pipeline/guardrails/*` para ter retorno; só o veredito da esteira conta.
- Não edite `okf/` nem este arquivo. Se o ticket muda algo que o bundle ou o manual
  descreve, diga em `notes` no arquivo de resultado; o Claude atualiza os dois na revisão.
- Leia só os conceitos de `okf/` que o ticket e a spec citam; ache o resto com
  `okf search okf <termo>` ou `grep`.
