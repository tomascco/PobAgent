---
type: Decision
title: Windows nativo sobre o PoB instalado
description: No Windows, a ferramenta usa o LuaJIT, as DLLs e os dados do PoB instalado, sem WSL; o que o sistema faz de outro jeito fica em módulos próprios.
tags: [runtime, windows, security]
timestamp: 2027-01-01T00:00:00Z
---

# Decisão

- O código é o mesmo do [Linux](headless-runtime.md). O `platform.lua` diz o sistema e onde está o
  PoB, e `agent/win/` tem o que substitui o shell, o `curl` e as bibliotecas do sistema.
- Roda no **`lua51.dll` do PoB instalado**, com os dados dele, e dispensa o submodule `pob/`. Um host
  pequeno em C# carrega a DLL, e o `setup.ps1` o compila com o compilador que já vem no Windows.
- O `setup.ps1` baixa para `vendor/`, fora do git, o Penlight, o argparse e os dois arquivos headless
  que o PoB instalado não traz. Cada download é **fixado por commit**, que não muda de conteúdo como uma
  tag pode mudar.
- Como instalar e usar está no `WINDOWS.md`, na raiz do repositório.

O dono usa Linux. Quem mexe em `agent/src` confere se o código novo depende do shell, de `/` nos
caminhos ou de uma biblioteca que `agent/win/` não tem. A esteira não testa o Windows.

# Segurança

- **`Settings.xml`**: o Windows abre o mesmo arquivo por vários nomes: pontos ou espaços no fim, um
  stream (`::$DATA`) e pastas que voltam a ele (`Settings.xml/.`, `Settings.xml/x/..`). O `guard.lua`
  pergunta ao próprio Windows que arquivo o caminho abre, o que também resolve links simbólicos.
- **Token**: fica em `.config/pob-agent`, no `USERPROFILE`, mesmo com `HOME` definido. Não há
  `chmod`: valem as permissões do perfil. O lock é um arquivo aberto sem compartilhamento, e o Windows o solta se o processo acabar.
- **Rede**: o `lcurl` do PoB roda dentro do processo, então o token não passa por linha de comando
  nem pelo disco. O certificado é sempre verificado, sem a opção do PoB que desliga isso.
- **Porta do login**: com `SO_EXCLUSIVEADDRUSE`, porque no Windows outro programa com
  `SO_REUSEADDR` poderia tomar a porta.

# Testar sem Windows

O Wine roda o `lua51.dll` de `pob/runtime` com um host equivalente e um prefixo descartável. Serve para
comparar as saídas com as do Linux e testar o `guard.lua`. Não serve para duas coisas: o .NET do
`host.cs` e a verificação de certificado, que o Schannel do Wine aceita sempre.
