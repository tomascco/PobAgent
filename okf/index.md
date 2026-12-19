---
okf_version: "0.1"
---

# PobAgent — bundle de conhecimento

Interface agêntica para o Path of Building (PoE2): uma CLI em Lua que carrega o
PoB sem GUI (headless) para um agente ler builds, calcular what-ifs e fazer buscas
ponderadas no trade. Aqui ficam as decisões de design e o que se sabe do PoB por
dentro, para não precisar redescobrir.

# Áreas

* [Design](design/) - decisões da v1: escopo, repositório, runtime, CLI, entrada do build, login no trade, padrões da busca e restrições de defesa.
* [PoB por dentro](pob/) - como o PoB se comporta em headless: o wrapper, o modelo do build, a calculadora de what-if e o pipeline de trade.
* [Workflow](workflow/) - a esteira, os guardrails e a verificação de paridade com a GUI.
