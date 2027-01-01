---
type: Decision
title: Escopo da v1 — busca no trade com what-if, só leitura
description: A v1 só faz a busca ponderada no trade e ranqueia cada anúncio pelo que muda no build; não edita nada.
tags: [scope, trade]
timestamp: 2027-01-01T00:00:00Z
---

# Contexto

O objetivo do projeto é conversar com o Claude sobre um build do Path of Building e
deixar que ele use o motor do PoB: ler stats, simular trocas, editar o build,
consultar dados do jogo. O que motivou tudo foi a busca no trade: montar na GUI a
query de "Trade for these items" (mods obrigatórios, pesos, preço, nível) é
trabalhoso, e o dono quer só descrever o que procura.

# Decisão

A v1 entrega **só a busca no trade**, com o what-if que ela exige:

- o dono descreve o pedido em linguagem natural ("mantendo minhas defesas, procure
  um anel com mais dano");
- o Claude traduz para as opções da busca ([padrões](trade-search-defaults.md)) e
  as [restrições de defesa](defense-constraints.md);
- a ferramenta gera a query ponderada como o PoB faz, executa no trade2, avalia cada
  anúncio no build e devolve o que melhora e o que piora;
- o Claude recomenda.

O build é **só lido** ([entrada](build-input.md)). A GUI do PoB continua sendo a
interface visual; não há UI nova.

# Fora da v1

- Editar o build e gravar o XML (equipar item, trocar gema, alocar nó).
- Servidor MCP ([CLI primeiro](cli-first.md)).
- Ponte com a GUI aberta, ao vivo.
- GUI nativa no Linux (o Wine basta).
- Import code e pobb.in (exigem `Inflate` e rede no headless).
- Importar personagem da conta GGG.
- Otimização ativa (o agente testar muitas variações sozinho).

# Depois da v1

Já existem, sempre sem escrever no build: análise de stats (`stats`, `show`, `weights`), what-if livre
(`simulate`, `anoints`) e consulta de mods (`mods`). Como cada um funciona está na [CLI](cli-first.md).
Continuam no plano a edição do build e o resto da lista acima.
