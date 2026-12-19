# PoB por dentro

Fatos levantados no clone de upstream em `dev` `2e216b11f`, 21 commits depois de
`v0.26.0`. Entre os dois, só `ItemsTab.lua`, `TradeQuery.lua`, `Calcs.lua` e
`PassiveSpec.lua` mudaram, e pouco: os nomes de função valem; números de linha,
confira no submodule.

* [HeadlessWrapper](headless-wrapper.md) - como o PoB roda sem GUI, o que os stubs fazem e o que falta.
* [Modelo do build](build-model.md) - onde o build vive, onde ficam os resultados e como editar e recalcular.
* [Calculadora de what-if](misc-calculator.md) - `getMiscCalculator`: calcula um override sem mexer no build.
* [Pipeline de trade](trade-pipeline.md) - pesos, query, rede, autenticação, limite de requisições e avaliação dos anúncios.
