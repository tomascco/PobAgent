# Design da v1

* [Escopo da v1](v1-scope.md) - busca no trade com what-if por item, só leitura do build; o resto fica para depois.
* [Layout do repositório](repository-layout.md) - repo pequeno no Forgejo com o PoB como submodule fixado na versão do portable.
* [Runtime headless](headless-runtime.md) - LuaJIT nativo no Linux carregando `pob/src`, com os shims no nosso loader.
* [Windows nativo](windows.md) - o mesmo código sobre o PoB instalado, com o LuaJIT, as DLLs e os dados dele.
* [CLI primeiro](cli-first.md) - CLI com saída JSON chamada pelo agente via Bash; MCP fica para depois.
* [Entrada do build](build-input.md) - o XML que a GUI salva, lido de uma pasta configurável; sem sincronização ao vivo.
* [Login no trade](trade-auth.md) - OAuth próprio com o client id do PoB, token isolado que nem o agente lê.
* [Padrões da busca no trade](trade-search-defaults.md) - contrato das opções, pesos padrão e formato da saída.
* [Restrições de defesa](defense-constraints.md) - regras sobre os stats finais do build, em três modos.
