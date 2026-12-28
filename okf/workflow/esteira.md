---
type: Decision
title: Implementação pela esteira do control-plane
description: A v1 vira spec e tickets e é implementada pela esteira; o projeto segue o molde do kitnet_manager, e o PoB chega ao clone da run por um cache só leitura em /opt, ligado pelo .pipeline/setup.
tags: [workflow, pipeline]
timestamp: 2026-12-19T00:00:00Z
resource: ~/trabalho/control-plane/.okf/pipeline/dev-pipeline.md
---

# Decisão

- Depois da sessão de grilling: `to-spec`, `to-tickets`, publicar no Forgejo e
  rodar com `pipeline run` ou `pipeline auto`. A primeira feature, `headless-stats`,
  está em andamento desde 2026-12-19.
- Preparação do projeto no molde do `kitnet_manager`: `AGENTS.md`, `docs/agents/`
  e `.pipeline/`.

# Guardrails

- `10-tests`: o runner do `busted` rodado pelo `luajit`, **offline**. Respostas do
  trade2 gravadas como fixtures; sem OAuth nem rede. Dois cuidados no comando:
  `--ignore-lua`, porque o `busted` não consegue se reabrir pelo `lua` do `.busted` a
  partir de um `luajit -e`; e a pasta atual sai do `package.path`, senão um `busted/`
  no repositório substitui o runner e o guardrail passa sem rodar nenhum teste.
- **Testes em paralelo**: o `10-tests` divide a suíte em partes, até 8 ao mesmo tempo, e um só
  processo com o PoB carregado (`agent/spec/warm.lua`) atende todas. Cada execução da
  ferramenta é um `fork` dele, então nenhuma vê o que a outra fez.
  - Continuam no executável real os testes sobre a partida, a entrada padrão ou um PoB
    alterado, e todo o `stats_spec`. O `warm_spec` compara os dois jeitos.
  - O guardrail falha se as partes não virem os mesmos testes ou se algum não rodar
    (`.pipeline/shard.lua`).
  - Os testes do login ficam todos na mesma parte, um depois do outro: o login usa três portas
    fixas, e em partes diferentes eles às vezes falhavam com `address already in use`.
  - Um processo só, e não um por parte, por causa da memória: a run tem 4 GB, e seis deles já
    passavam disso.
  - Medido em 2026-12-27, com um jogo aberto: de 580 s para uns 105 s.
- Os guardrails vêm da `main`, mas rodam sobre os arquivos da branch do ticket, com o
  `.busted` e o `.luacheckrc` dela. Corrigir um desses dois na `main` só chega a um
  ticket em andamento depois de um rebase.
- `20-luacheck`: lint.
- A [paridade com a GUI](parity-check.md) entra nos testes: uma cópia de um build
  salvo pela GUI (`agent/spec/fixtures/gui-build.xml`, protegida) traz os números
  esperados. Antes ficava fora, porque dependia de o dono ditar os números.
- `lua51-busted`, `luacheck` e `lua51-luautf8` vêm do pacman. O `lua51-busted` não
  instala o executável `busted`, só os módulos.

# O PoB no clone da run (gambiarra provisória)

A esteira monta o clone com `git init` + `fetch` de um branch
(`pipeline/lib/pipeline/clone.rb`): o ponteiro do submodule vem, o conteúdo de
`pob/` não.

Enquanto a esteira não monta submodules, o PoB fica num cache do host em
`/opt/pob-agent/pob/<sha>/` (só `src/` e `runtime/lua/`, ~444 MB), de dono root. O
jail da esteira enxerga `/opt` e esconde o `$HOME`. O `.pipeline/setup` lê o SHA
fixado (`git rev-parse HEAD:pob`) e cria os links `pob/src` e `pob/runtime/lua`
para o cache. Se o cache do SHA não existe, o setup falha e diz como preencher.

- Testado num clone simulado dentro do ai-jail: os links funcionam, a escrita em
  `pob/` dá "permissão negada" e o `git status` fica limpo, porque o conteúdo de
  um gitlink não entra no status.
- Mover o submodule para outro SHA pede preencher o cache do novo SHA no host
  antes da run. O comando está no cabeçalho do `.pipeline/setup`.
- Se o PoB tentar gravar algo em `pob/src` no headless, isso falha na esteira.
- Também verificado: o jail enxerga o `luajit` e os módulos do `lua51-busted` em `/usr`.

A solução definitiva, no control-plane: a esteira lê o SHA do gitlink na base e
monta `<cache do host>/<sha>` só leitura em `<clone>/pob` nos jails do agente, do
setup e dos guardrails (o `--map` do ai-jail já é só leitura). O host controla a
raiz do cache e o projeto só escolhe o SHA.
