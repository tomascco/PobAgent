-- busted helper: keeps one of every `count` tests, starting at the `index`-th, and writes the
-- names of all of them to `list`, so that 10-tests can tell that every shard saw the same ones.
-- Usage: --helper .pipeline/shard.lua -Xhelper <index> -Xhelper <count> -Xhelper <list>
local index, count, list = tonumber(arg[1]), tonumber(arg[2]), assert(io.open(arg[3], "w"))

return function(busted)
	local seen = 0
	local function keep(name)
		seen = seen + 1
		list:write(name, "\n")
		list:flush()
		return nil, seen % count == index % count
	end
	for _, descriptor in ipairs({ "it", "pending" }) do
		busted.subscribe({ "register", descriptor }, keep, { priority = 1 })
	end
	return true
end
