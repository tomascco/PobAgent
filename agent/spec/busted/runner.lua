-- lua51-busted's `lua` directive (set in .busted) re-executes the runner under
-- the interpreter it names. When the runner is started with `luajit -e` there
-- is no script path to re-execute, so busted aborts before loading a spec.
-- The guardrail already runs under LuaJIT, so force the directive off.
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
	-- Only when started with `luajit -e`: a real script path can be re-executed
	-- by busted itself, so leave the directive alone in that case.
	if not arg or not arg[0] then
		-- luacheck: push ignore 121 122
		arg = arg or {}
		arg[#arg + 1] = "--ignore-lua"
		-- luacheck: pop
	end
	return runner(options)
end
