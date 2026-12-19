---
type: Decision
title: Login OAuth próprio para o trade, token isolado
description: A ferramenta faz o próprio login OAuth com o client id do PoB e guarda o token num arquivo que nunca é impresso nem lido pelo agente.
tags: [trade, auth, security]
timestamp: 2026-12-19T00:00:00Z
---

# Contexto

A API de busca do trade2 exige OAuth com o escopo `account:trade`; o PoB não usa
POESESSID ([pipeline de trade](../pob/trade-pipeline.md)). Sem token, o PoB só gera
um link para o navegador.

# Decisão

- A ferramenta faz **o próprio login** (PKCE, callback em localhost, como o
  `LaunchServer.lua` do PoB), em vez de reaproveitar o token da GUI: os dois
  renovando o mesmo refresh token poderiam se derrubar.
- Usa o client id `pob` e o User-Agent do PoB. É o código do PoB rodando, para uso
  pessoal, em volume baixo e respeitando o limitador de requisições do PoB. Se a
  ferramenta for usada por outras pessoas, essa decisão volta a ser discutida
  (registrar uma aplicação própria na GGG).
- O token fica em `~/.config/pob-agent/`, com permissão `600`, fora do repo.
- A ferramenta **nunca imprime** o token. O `curl` o recebe por stdin
  (`-K -`), não por argumento, para não aparecer na lista de processos.
- **O agente nunca lê** esse arquivo, nem o `Settings.xml` do PoB (onde a GUI
  guarda o token dela). Pedido explícito do dono.
