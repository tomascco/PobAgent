-- busted helper: keeps one of every `count` tests, starting at the `index`-th, and writes the
-- names of all of them to `list`, so that 10-tests can tell that every shard saw the same ones.
-- The tests of the files in `together` all go to the first shard, one after the other.
-- Usage: --helper .pipeline/shard.lua -Xhelper <index> -Xhelper <count> -Xhelper <list>
local index, count, list = tonumber(arg[1]), tonumber(arg[2]), assert(io.open(arg[3], "w"))

-- The login takes one of three fixed ports, so its tests cannot run at the same time.
local together = { ["login_spec.lua"] = true }

return function(busted)
	-- The name of the spec file that is being read, without its folder.
	local function current_file()
		local context = busted.context.get()
		while context and context.descriptor ~= "file" do
			context = busted.context.parent(context)
		end
		return context and context.name:match("[^/]+$")
	end

	local seen = 0
	local function keep(name)
		list:write(name, "\n")
		list:flush()
		if together[current_file()] then
			return nil, index == 1
		end
		seen = seen + 1
		return nil, seen % count == index % count
	end
	for _, descriptor in ipairs({ "it", "pending" }) do
		busted.subscribe({ "register", descriptor }, keep, { priority = 1 })
	end
	return true
end
