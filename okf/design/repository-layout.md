---
type: Decision
title: Repo pequeno com o PoB como submodule fixado
description: O PobAgent guarda só o código novo; o PoB entra como submodule do GitHub, fixado na mesma versão do portable que o dono usa.
tags: [repository, pob]
timestamp: 2026-12-26T00:00:00Z
resource: https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2
---

# Decisão

- Repositório `~/trabalho/PobAgent`, no Forgejo do dono.
- `pob/` é um submodule que aponta para o GitHub do PoB-PoE2. O Forgejo guarda só o
  ponteiro: o histórico do PoB tem ~1,7 GB, quase tudo imagens da árvore passiva
  (`src/TreeData/`), e não deve ir para o Forgejo.
- O submodule fica **fixado na versão do portable em uso** (hoje a 0.28.1,
  `60e8e7c4b`). Em geral é a tag da versão, mas nem toda versão ganha uma: a 0.28.1 é
  só o commit "Release 0.28.1" na `master` do upstream, de onde o portable se atualiza. Cálculo igual ao da GUI depende de ser o mesmo código. Atualizar o
  PoB é um commit explícito que move o submodule, feito quando o portable for
  atualizado. O sinal é o aviso de versão do `stats` ([entrada do build](build-input.md#cuidado)).
- O código do projeto fica em `agent/`. **Nenhum arquivo de `pob/` é editado**: o
  que falta para rodar headless é resolvido no nosso loader
  ([runtime](headless-runtime.md)). Se um patch no PoB virar inevitável, ele vai
  como PR upstream, aberto pelo dono.
- O Claude é aberto na raiz do PobAgent; tudo fica abaixo dela, sem trocar de pasta.

# Como o submodule foi criado

`git submodule add --reference <clone local do PoB> --dissociate <url> pob`: copiou
os objetos do clone que já existia (sem baixar de novo e sem depender dele depois).
Num clone novo do PobAgent, `git submodule update --init` baixa do GitHub.

# Alternativas descartadas

- Fork do PoB no Forgejo: levaria o histórico de 1,7 GB.
- Repo aninhado ignorado dentro do clone do PoB: não registra qual versão do PoB o
  código usa.
