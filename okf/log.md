# 2026-12-19

- Bundle criado a partir da sessão de grilling que definiu a v1 (busca no trade com
  what-if, CLI em LuaJIT nativo, PoB como submodule fixado em `v0.26.0`). Fatos do
  PoB levantados no clone de upstream em `dev` `2e216b11f`.

- O PoB chega ao clone da run por uma gambiarra: cache só leitura em
  `/opt/pob-agent/pob/<sha>/` ligado pelo `.pipeline/setup`. Testes rodam pelo
  runner do `lua51-busted` no `luajit`.
- A paridade com a GUI passa a ser automática e entra nos testes da esteira: a GUI
  grava os próprios stats no XML. Boot medido e armadilha do XML inválido registrada.
- Aprendido na entrega do `pob-agent stats`: onde o PoB procura o `Settings.xml` em
  headless, de onde ler os stats com precisão total, os códigos de erro da CLI e por
  que o `10-tests` ignora um `busted` do repositório.
