# Issue tracker: Forgejo, publicado a partir de rascunhos markdown

Specs e tickets vivem no Forgejo (`origin`, `https://git.t0.je/tomascco/PobAgent`):
a spec é um **milestone**, o ticket é um **issue** e a entrega é um **pull request**.
Nascem como rascunho em `.scratch/` e são publicados com `pipeline publish`.

## Convenções

- Uma feature por pasta: `.scratch/<feature-slug>/`, com `spec.md` e um arquivo por
  ticket em `issues/<NN>-<slug>.md`, numerado a partir de `01`.
- A primeira linha do ticket é `# NN: Título`. A linha `**Blocked by:** 01, 02` (ou
  `None`) vira dependência entre os issues.
- Rascunhos nunca entram em commit. `pipeline publish .scratch/<feature-slug>` cria o
  milestone e os issues e apaga a pasta.
- O estado é uma label `status/*` no issue. `status/ready-for-agent` é a aprovação do
  dono; as outras só a esteira muda. Issue fechado é ticket pronto.
- Comentários ficam no issue ou no pull request.
- Specs e tickets em inglês.

## Quando uma skill disser "publicar no issue tracker"

Escreva os rascunhos, mostre ao dono e rode `pipeline publish` quando ele concordar.

## Quando uma skill disser "buscar o ticket"

Rode `pipeline show <número>` na raiz do repo. A spec publicada é editada no corpo do
milestone.
