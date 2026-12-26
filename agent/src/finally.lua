-- Runs an action and then its cleanup, also when the action raises. The first Ctrl-C is
-- such an error: LuaJIT raises "interrupted!" as soon as Lua code runs again.

local function finish(cleanup, ok, ...)
	cleanup()
	if not ok then
		error((...), 0)
	end
	return ...
end

-- Returns what the action returns.
return function(action, cleanup)
	return finish(cleanup, pcall(action))
end
