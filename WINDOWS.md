# pob-agent no Windows

Roda direto no Windows, sem WSL, sobre o Path of Building (PoE2) já instalado: usa o
LuaJIT, as DLLs e os dados dele. O submodule `pob/` não é necessário.

## Instalar

1. Instale o Path of Building Community (PoE2), na versão que está em `setup.ps1`.
2. Na pasta do projeto, rode `.\setup.ps1`. Ele baixa para `vendor/` o Penlight, o argparse e
   os dois arquivos headless do PoB, e compila o `agent/win/host.cs` com o compilador do
   próprio Windows.
3. Confira a paridade com a interface: `.\pob-agent.cmd stats agent\spec\fixtures\gui-build.xml --check`

Se o script for bloqueado pela política de execução do PowerShell, veja
`Get-Help about_Execution_Policies`.

## Usar

Onde o [manual](AGENTS.md) diz `./pob-agent`, use `.\pob-agent.cmd`. Os builds vêm de
`Documentos\Path of Building (PoE2)\Builds`.

| Variável | Para |
|---|---|
| `POB_AGENT_POB_DIR` | PoB instalado em outra pasta |
| `POB_AGENT_BUILDS_DIR` | outra pasta de builds |

O login fica em `%USERPROFILE%\.config\pob-agent\token.json`.

No PowerShell, passe o pedido por arquivo (`--request pedido.json`): o pipe do PowerShell 5.1
pode trocar a codificação do texto.

## Ao atualizar o PoB

Mude `$pobVersion` e `$pobCommit` em `setup.ps1`, rode-o de novo e repita o `stats --check`.

## Limites

- Os testes em `agent/spec` usam ferramentas do Linux e ainda não rodam no Windows.
- O link que a busca dá para um anúncio pode abrir uma pesquisa vazia no site, mesmo com o item
  ainda à venda. Nesse caso, procure pelo vendedor e pelo preço.
