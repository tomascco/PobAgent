---
type: Decision
title: Login OAuth próprio para o trade, token isolado
description: A ferramenta faz o próprio login OAuth com o client id do PoB e guarda o token num arquivo que nunca é impresso nem lido pelo agente.
tags: [trade, auth, security]
timestamp: 2026-12-26T00:00:00Z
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
- O token fica em `~/.config/pob-agent/token.json`, com permissão `600`, fora do repo.
- A ferramenta **nunca imprime** o token. O `curl` o recebe pela
  entrada padrão (`--config -`), não por argumento, para não aparecer na lista de
  processos. As opções chegam a ele por um pipe nomeado, nunca pelo disco.
- **O agente nunca lê** esse arquivo, nem o `Settings.xml` do PoB (onde a GUI
  guarda o token dela). Pedido explícito do dono.

# Cuidados do login e da renovação

- **State**: a volta do navegador só vale com o `state` deste login, tanto o código
  quanto a recusa. Sem isso, outra página poderia encerrar o login.
- **Lock**: pedir e gravar tokens acontece com um lock em `~/.config/pob-agent/lock`
  (permissão `600`). Uma renovação invalida o refresh token anterior, então dois
  `pob-agent` ao mesmo tempo se derrubariam. A espera vai até 90 s e acaba em
  `token_not_stored`; quem esperou relê o arquivo antes de renovar.
- **Espaço reservado**: o arquivo novo é criado e recebe 4096 bytes antes do pedido ao
  site. Pasta sem permissão ou disco cheio aparecem antes de o token antigo deixar de
  valer. Por isso o arquivo termina em espaços. No btrfs, que grava em outro lugar ao
  sobrescrever, isso diminui o risco, mas não o elimina.
- **Troca em um passo**: o arquivo novo toma o lugar do antigo com um `rename`, então
  nunca há um token pela metade.
