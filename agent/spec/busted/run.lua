-- The script busted re-executes under the interpreter named by the `lua`
-- directive of .busted; see runner.lua next to it.
require("busted.runner")({ standalone = false })
