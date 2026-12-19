-- The tests guardrail starts busted with `luajit -e`, and the protected
-- .busted sets the `lua` directive, which makes busted re-execute its own
-- script under that interpreter. With `-e` there is no script (arg[0] is nil)
-- and busted aborts before loading a spec. This module is found first through
-- the repository root's `busted` link; it gives busted a real script to
-- re-execute, run.lua next to it, so the directive is honoured, not skipped.
-- Drop it (and the link) once .busted or the guardrail no longer conflict.
local function find_system_runner()
	for entry in package.path:gmatch("[^;]+") do
		if not entry:match("^%./%?%.lua$") and not entry:match("^%./%?/init%.lua$") then
			local path = entry:gsub("%?", "busted/runner")
			local file = io.open(path, "r")
			if file then
				file:close()
				return path
			end
		end
	end
end

local path = assert(find_system_runner(), "cannot find the system busted.runner")
local runner = assert(dofile(path))

return function(options)
	if arg and not arg[0] then
		-- luacheck: push ignore 122
		arg[0] = "agent/spec/busted/run.lua"
		-- luacheck: pop
	end
	return runner(options)
end
