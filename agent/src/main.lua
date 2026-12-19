local root = assert(os.getenv("POB_AGENT_ROOT"), "POB_AGENT_ROOT is not set; run the pob-agent executable")
package.path = root .. "/agent/src/?.lua;" .. package.path

local cli = require("cli")
os.exit(cli.main(arg, root))
