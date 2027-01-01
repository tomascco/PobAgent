local root = assert(os.getenv("POB_AGENT_ROOT"), "POB_AGENT_ROOT is not set; run the pob-agent executable")
-- The current folder leaves the search paths: the command runs from anywhere,
-- and a dkjson.lua or lfs.so lying there must not stand in for the library.
package.path = root .. "/agent/src/?.lua;" .. package.path:gsub("^%.[/\\]%?%.lua;", "")
package.cpath = package.cpath:gsub("^%.[/\\]%?%.so;", ""):gsub("^%.[/\\]%?%.dll;", "")

-- On Windows, the libraries that the system does not have come from agent/win, from
-- vendor/ (see setup.ps1) and from the installed PoB.
local platform = require("platform")
if platform.windows then
	local layout = platform.pob_layout(root)
	package.path = root .. "/agent/win/?.lua;" .. root .. "/vendor/lua/?.lua;" .. layout.runtime .. "/?.lua;"
		.. package.path
	if layout.natives then
		package.cpath = layout.natives .. "/?.dll;" .. package.cpath
	end
end

-- Before anything opens a file: the build named on the command line counts too.
require("guard").install()

local cli = require("cli")
os.exit(cli.main(arg, root))
