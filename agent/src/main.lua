local root = assert(os.getenv("POB_AGENT_ROOT"), "POB_AGENT_ROOT is not set; run the pob-agent executable")
-- The current folder leaves the search paths: the command runs from anywhere,
-- and a dkjson.lua or lfs.so lying there must not stand in for the library.
package.path = root .. "/agent/src/?.lua;" .. package.path:gsub("^%./%?%.lua;", "")
package.cpath = package.cpath:gsub("^%./%?%.so;", "")

-- Before anything opens a file: the build named on the command line counts too.
require("guard").install()

local cli = require("cli")
os.exit(cli.main(arg, root))
