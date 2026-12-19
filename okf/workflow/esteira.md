---
type: Decision
title: Implementação pela esteira do control-plane
description: A v1 vira spec e tickets e é implementada pela esteira; o projeto segue o molde do kitnet_manager, e o conteúdo do submodule no clone da run ainda está em aberto.
tags: [workflow, pipeline]
timestamp: 2026-12-19T00:00:00Z
resource: ~/trabalho/control-plane/.okf/pipeline/dev-pipeline.md
---

# Decisão

- Depois da sessão de grilling: `to-spec`, `to-tickets`, publicar no Forgejo e
  rodar com `pipeline run`. Ainda não começou (o dono está mudando a esteira).
- Preparação do projeto no molde do `kitnet_manager`: `AGENTS.md`, `docs/agents/`
  e `.pipeline/`.

# Guardrails

- `10-tests`: o runner do `busted` rodado pelo `luajit`, **offline**. Respostas do trade2 gravadas como
  fixtures; sem OAuth nem rede.
- `20-luacheck`: lint.
- A [paridade com a GUI](parity-check.md) fica fora: depende dos números que o dono
  lê na GUI.
- `lua51-busted`, `luacheck` e `lua51-luautf8` vêm do pacman. O `lua51-busted` não
  instala o executável `busted`, só os módulos. Falta confirmar que o jail
  enxerga os pacotes do sistema em `/usr`.

# Em aberto: o PoB no clone da run

A esteira monta o clone com `git init` + `fetch` de um branch
(`pipeline/lib/pipeline/clone.rb`): o ponteiro do submodule vem, o conteúdo de
`pob/` não. Opções:

- O `.pipeline/setup` do projeto faz um clone raso e esparso do PoB no SHA fixado,
  só `src/` e `runtime/lua/`, sem imagens (o headless não carrega imagem), com
  `github.com` no `allow-hosts`. Não muda a esteira. Tamanho a medir.
- A esteira ganha suporte a submodules ou monta um cache local do PoB no jail, só
  leitura. Trabalho no control-plane.
