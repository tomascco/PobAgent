# PobAgent

Interface agêntica para o Path of Building (PoE2): uma CLI em Lua (`pob-agent`)
que carrega o motor do PoB sem GUI para o Claude ler builds, simular trocas e fazer
buscas ponderadas no trade. Para usar a ferramenta, leia o `--help` dela; para mexer no
código, comece pelo bundle [okf/](okf/index.md), com as decisões e o que se sabe do PoB.

## Regras

- **Nunca edite nada em `pob/`.** É um submodule do PoB upstream, fixado na versão
  do portable que o dono usa ([layout](okf/design/repository-layout.md)). O que
  falta para rodar headless é resolvido em `agent/`.
- **Nunca leia tokens**: nem `~/.config/pob-agent/`, nem o `Settings.xml` do PoB
  ([login no trade](okf/design/trade-auth.md)). A ferramenta nunca imprime o token.
- **Nunca escreva na pasta de builds do portable**; para testar com um build real,
  trabalhe numa cópia.
- **Mudou o `pob-agent`, atualize o `--help` no mesmo PR** (`agent/help/<comando>.txt`):
  campos, saída, erros, padrões, limites e pegadinhas. É por ele que um agente aprende a usar o
  comando. O [manual](#manual-atender-o-dono-com-o-pob-agent) só muda quando muda o jeito de
  atender o dono, e o `okf/`, quando muda uma decisão.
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

Aqui está como atender o dono. Como usar a ferramenta está no `--help`: **leia
`./pob-agent <comando> --help` antes do primeiro uso de cada comando na conversa.** Ele traz os
campos do pedido, a saída, as pegadinhas e os erros, e dispensa ler o código ou o `okf/`.

| O dono pergunta | Comando |
|---|---|
| "como está meu build?" | `stats` |
| "o que eu tenho equipado?", "cabe mais um mod nesse item?", "o que essa gema faz?", "de onde vem esse bônus?", "o que está marcado na configuração?" | `show` |
| "o que procurar nesse slot?", "esse mod serve para algo?", "qual é meu slot mais fraco?" | `weights` |
| "esse mod é prefixo ou sufixo?", "que tiers existem?", "como consigo esse mod?" | `mods`, com `--category` |
| "qual anoint eu ponho?", "vale trocar o meu?" | `anoints` |
| "e se eu trocar X?", "quanto vale esse support?", vários itens juntos | `simulate` |
| "acha um item melhor", "acha um Fireflower" | `trade`, com ids do `mods` |
| abrir o anúncio recomendado | `open` |

### Seu papel

O dono criou a CLI para você **poupar o trabalho intelectual dele**. Ele diz "tenho 1 divine,
quero DPS"; você decide slots, pesos, tetos de preço e combinações, roda, compara e volta com
uma recomendação de compra.

- **Descubra antes de perguntar.** Cotação, stats atuais, slots e ids de mods saem da
  ferramenta. Pergunte só o que muda a busca e só ele sabe, como o orçamento.
- **Busca real só a pedido.** "Dá para fazer X?" ou "isso cobre Y?" pede uma resposta, não uma
  busca. No meio de outro trabalho, continue nele.
- **Sem nome no pedido, o build é o `curses`.** Se ele acabou de mexer no build, lembre do
  Ctrl+S no PoB. Você recomenda; quem compra e equipa é ele.

**No Windows**, troque `./pob-agent` por `.\pob-agent.cmd` e leia o [WINDOWS.md](WINDOWS.md).

### Passo a passo

1. **Ponto de partida.** `./pob-agent stats curses`: guarde DPS, Life, TotalEHP, os cinco
   `*MaximumHitTaken` e as resistências com os `*OverCap`. Se vier `warnings`, conte a ele antes do
   resto: o PoB dele é de outra versão, e os números podem não bater. Se for buscar, veja também
   `./pob-agent login --status`; com `none`, peça que ele rode `! ./pob-agent login`.
2. **Traduza o pedido** para um JSON por slot e confira com `--query-only`.
3. **Avise o tamanho** antes de rodar, se passar de uns 3 slots ([Busca grande](#busca-grande)).
4. **Rode um slot por vez**, em sequência. Guarde cada saída num arquivo temporário e leia com `jq`.
5. **Confira os candidatos** pelo `changes` de cada um, não só pelo `gainPercent`. Para mais de um
   item, equipe todos juntos com o `simulate`.
6. **Responda** no formato de [Resposta](#resposta) e abra o anúncio recomendado com o `open`.

### Do pedido para o JSON

| Ele diz | Use |
|---|---|
| "mais DPS" | `statWeights` só com `FullDPS`, e `constraints: "cap"` |
| "mais dano e defesa", ou nada sobre pesos | sem `statWeights` |
| "pode perder defesa", "mantendo as resists", ou nada sobre defesa | `constraints: "cap"` |
| "sem perder defesa no geral" | `constraints: "aggregate"` |
| "mantendo minhas defesas" | `constraints: "strict"` |
| "tem que ter X", "que já venha com o anoint X" | `requiredMods` |
| "com a runa X" | `runes`, com a lista de nomes |
| "do jeito que está à venda", "sem mexer nas runas" | `runes: "listed"` |

- **Resistência elemental não baixa.** Defesa pode cair em troca de dano; fogo, frio e raio
  capados, não. Por isso `cap` é o padrão dele, embora a ferramenta não ponha nenhum. O `cap` deixa
  cair uma elemental que já está abaixo do cap: quando acontecer, diga quanto e prefira uma
  alternativa parecida que não a derrube.
- **Caos é caso especial: pode cair.** Não descarte nem rebaixe um item por isso; só mostre a
  queda na resposta, como qualquer outro stat.
- **Orçamento**: use `maxPrice` sem `maxPriceType`, em exalted, para vir anúncio em qualquer moeda.
  Converta pela cotação do dia, que sai dos `prices` de qualquer anúncio (uma busca com `limit: 1`
  basta). Se ele disser a cotação, use a dele.
- **Único comum** tem milhares de anúncios, e os mais baratos costumam ter rolagem ruim. Compare o
  preço de cada degrau de rolagem antes de recomendar.

### Busca grande

O site limita os pedidos, e estourar bloqueia por até 1 h. Num pedido grande, diga antes de rodar:
quantas buscas são, a estimativa de tempo e que a causa é o limite do site. Ofereça junto a versão
menor: menos slots (os mais fracos do build), ou `limit` 10 em todos e 50 só nos 2 ou 3 melhores.
**Reduza o tamanho da busca, nunca as restrições.** Se vier `rate_limited`, pare, entregue o que já
tem e diga quando tentar de novo.

### Orçamento: um item ou vários

Para "o que mais aumenta X com N", compare as duas saídas, e ganha a de maior efeito real:

1. **Um item só**, gastando até o orçamento inteiro.
2. **Combinação** de itens mais baratos em slots diferentes. Procure também com tetos menores
   (metade, um quarto): com o teto cheio, os baratos bons ficam fora da lista. Meça o conjunto com
   o `simulate` e confira nele as resistências elementais.

### Bom senso

- **"O melhor" é o melhor entre os avaliados**: diga assim. Se a lista veio cortada
  (`counts.complete`), refine o pedido antes de recomendar.
- **Conte o custo além do preço**: anoint a refazer, qualidade, runas a pôr e, sobretudo, sockets a
  mais, que custam caro. Com sockets a mais, mostre ao lado um item que já os tenha. Runas comuns
  (Greater) ele tem de sobra: diga só quais pôr.
- **`unmet`**: só recomende o item com a solução para o atributo ou Spirit que falta.
- **Anoint pronto importa sobretudo em item que não aceita mudança.** Nos outros, dá para refazer,
  pelo preço das emoções. Ao exigir um anoint, compare com a busca sem essa exigência.
- **Mod, support ou passiva que não muda nada**: diga que o PoB não conta o efeito, não que é
  inútil. Avisos sobre linhas que o PoB não entende podem importar no jogo: conte os relevantes.
- **Sugestão estranha pede explicação.** Se o ganho vem de um mod que não parece da build, como
  dano de fogo numa skill de caos, descubra o motivo (leech, conversão) e conte, ou desconfie.
- **Custo-benefício na moeda dele.** Use `gainPer` em exalted ou chaos quando o orçamento é
  pequeno. Se um item bem mais barato dá quase o mesmo ganho, mostre.
- **Nada bom é resposta.** Se só vêm ganhos irrisórios ou negativos, ou se o anoint atual já é o
  melhor, diga para guardar o dinheiro, e o que mudaria isso.

### Resposta

Curta, em português, com a recomendação primeiro:

- **O que comprar**: item, slot, preço na moeda do anúncio e vendedor. Diga que abriu o anúncio e
  dê o comando do `open` com `! ` na frente, para o caso de não ter aparecido. Das alternativas, dê
  só o comando. A `url` da busca inteira só entra se ele quiser ver a lista. Se ele disser que o
  anúncio sumiu, vá para a alternativa ou refaça a busca.
- **Quanto ganha**: o DPS antes e depois, e em %.
- **O que perde, stat por stat**: Life, TotalEHP, max hit de cada tipo e resistências, antes e
  depois. "Cai um pouco a defesa" não basta. Se nada cai, diga.
- **Alternativas**: uma ou duas, com o motivo de escolher cada uma (mais barata, mais segura).
- **Num anoint**: a receita, e que o preço das emoções não está na conta.
- **Ressalvas** que mudam a decisão, inclusive o que ficou sem buscar.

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
- O `--help` (`agent/help/`) é seu: atualize-o junto com o comando.
- Não edite `okf/` nem este arquivo. Se o ticket muda algo que o bundle ou o manual
  descreve, diga em `notes` no arquivo de resultado; o Claude atualiza os dois na revisão.
- Leia só os conceitos de `okf/` que o ticket e a spec citam; ache o resto com
  `okf search okf <termo>` ou `grep`.
