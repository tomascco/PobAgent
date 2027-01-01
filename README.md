# PobAgent

CLI que carrega o motor do Path of Building (PoE2) sem a interface, para um agente ler builds,
simular trocas e buscar itens no trade. O manual está no [AGENTS.md](AGENTS.md).

## Windows

Roda direto no Windows, sem WSL, usando o Path of Building já instalado.

```powershell
.\setup.ps1
```

```powershell
.\pob-agent.cmd stats agent\spec\fixtures\gui-build.xml --check
```

Requisitos, variáveis e limites estão no [WINDOWS.md](WINDOWS.md).
