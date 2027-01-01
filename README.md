# PobAgent

CLI que carrega o motor do Path of Building (PoE2) sem a interface, para um agente ler builds,
simular trocas e buscar itens no trade. O manual está no [AGENTS.md](AGENTS.md).

## Novidade: Windows nativo

Agora roda direto no Windows, sem WSL, usando o Path of Building já instalado.

```powershell
.\setup.ps1
```

```powershell
.\pob-agent.cmd stats agent\spec\fixtures\gui-build.xml --check
```

Requisitos, variáveis e limites estão no [WINDOWS.md](WINDOWS.md).

- **Testado no Windows** com o PoB 0.28.1: leitura de builds (os stats batem com os da
  interface), `simulate`, `weights`, `anoints`, login e busca no trade.
- **Linux:** os caminhos anteriores foram mantidos, mas os testes de `agent/spec` ainda não
  foram rodados depois destas mudanças.
