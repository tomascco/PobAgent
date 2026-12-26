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
- Commits só em branches de feature, nunca na `main`. Conventional commits.
- Idioma: inglês no código, mensagens, commits, specs e tickets; português no
  bundle, neste arquivo e em `docs/agents/`.

## Comandos

- Testes: `.pipeline/guardrails/10-tests` (o `lua51-busted` não põe `busted` no
  PATH, então o guardrail chama o runner pelo LuaJIT).
- Lint: `luacheck agent`
- Dependências do sistema (pacman): `luajit`, `lua51-luautf8` (não o
  `lua-luautf8`, que é Lua 5.4), `lua51-dkjson`, `lua51-filesystem`,
  `lua51-penlight`, `lua51-argparse`, `lua51-socket`, `curl`, `lua51-busted` (não o
  `busted`), `luacheck`; só para os testes, `openssl`.
- Antes de escrever um parser, encoder ou binding de sistema, use a biblioteca que
  já existe: `argparse` para argumentos, `dkjson` para JSON, `lfs` e Penlight (`pl.*`)
  para pastas, caminhos, arquivos e processos, o `xml` do PoB para XML.
- Submodule num clone novo: `git submodule update --init`.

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
- Não edite `okf/`. Se o ticket muda algo que o bundle descreve, diga em
  `notes` no arquivo de resultado; o Claude atualiza o bundle na revisão.
- Leia só os conceitos de `okf/` que o ticket e a spec citam; ache o resto com
  `okf search okf <termo>` ou `grep`.
