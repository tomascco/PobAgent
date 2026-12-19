# Documentação de domínio

O conhecimento de domínio fica no **bundle OKF** em `okf/`, não em `GLOSSARY.md`
nem em `docs/adr/`.

| Convenção do Matt | Neste repo |
|---|---|
| `GLOSSARY.md` | Conceitos em `okf/<área>/`, um por arquivo, listados no `index.md` de cada pasta |
| `docs/adr/NNNN-*.md` | Conceitos com `type: Decision` em `okf/<área>/` |
| Vários contextos | Áreas são pastas: `design/`, `pob/`, `workflow/`; `okf/index.md` é o mapa |

## Antes de explorar

- `okf/index.md`, o `index.md` da área e `okf/log.md`.
- CLI: `okf dirs okf`, `okf index okf --dir <área>`, `okf search okf <termo>`.

## Quando `/domain-modeling` fechar um termo ou decisão

- Nunca crie `GLOSSARY.md` nem `docs/adr/`. Escreva ou atualize o conceito em
  `okf/<área>/` (frontmatter, `index.md` da pasta, entrada no `okf/log.md`,
  `okf validate okf` e `okf lint okf` limpos).

## Conflito com decisões

Se a saída contradiz um conceito `Decision`, diga em vez de passar por cima.
