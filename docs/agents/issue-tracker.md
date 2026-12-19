# Issue tracker: markdown local, publicado no Forgejo

Specs e tickets nascem como markdown em `.scratch/` e vão para o Forgejo com
`pipeline publish`.

## Convenções

- Uma feature por pasta: `.scratch/<feature-slug>/`.
- A spec é `.scratch/<feature-slug>/spec.md`.
- Um arquivo por ticket em `.scratch/<feature-slug>/issues/<NN>-<slug>.md`,
  numerado a partir de `01`; nunca um arquivo único com todos.
- O estado de triagem é uma linha `Status:` perto do topo de cada ticket.
- Comentários e histórico vão no fim do arquivo, sob `## Comments`.
- Specs e tickets em inglês.

## Quando uma skill disser "publicar no issue tracker"

Crie o arquivo em `.scratch/<feature-slug>/` (criando a pasta se precisar).

## Quando uma skill disser "buscar o ticket"

Leia o arquivo indicado, ou o issue no Forgejo pelo número
(`pipeline show <caminho|número>`).
