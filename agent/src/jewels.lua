-- The jewels that PoB's query generator can search for: the types of common jewel and the
-- special ones, which are unique jewels that it searches for by name.
-- luacheck: globals new
local tablex = require("pl.tablex")

local jewels = {}

-- The types that PoB's trade pane offers for a jewel socket. The generator takes no other.
jewels.types = { "Base", "Radius" }

local base_of_type = { Base = "Diamond", Radius = "Time-Lost Diamond" }

-- `corrupted` tells the jewels that only exist corrupted.
local specials = {
	{ name = "Megalomaniac", base = "Diamond", corrupted = true },
	{ name = "Heart of the Well", base = "Diamond" },
	{ name = "Against the Darkness", base = "Time-Lost Diamond" },
	{ name = "Pale Sovereign's Demand", base = "Diamond", corrupted = true },
}

jewels.special_names = tablex.imap(function(special)
	return special.name
end, specials)

local function invalid(message)
	return nil, { code = "invalid_request", message = message }
end

-- The text of an item like those the request asks for, and how to call it in a message; or
-- nil and the error.
local function sample_of(request)
	if not request.special then
		if not request.jewelType then
			return invalid("missing field 'jewelType' for '" .. request.slot .. "'; types: "
				.. table.concat(jewels.types, ", "))
		end
		return "Rarity: RARE\nSample\n" .. base_of_type[request.jewelType],
			"a jewel of the type '" .. request.jewelType .. "'"
	elseif request.jewelType then
		return invalid("'jewelType' does not go with 'special'")
	end
	local name = request.special.itemName
	local special = specials[tablex.find(jewels.special_names, name)]
	if special.corrupted and not request.includeCorrupted then
		return invalid("'includeCorrupted' cannot be false for '" .. name .. "', which is always corrupted")
	end
	return "Rarity: UNIQUE\n" .. name .. "\n" .. special.base, "'" .. name .. "'"
end

-- The generator's item category for the jewel that the request asks for in its slot, a jewel
-- socket, or nil and the error. `sockets` are the names of the sockets that can be searched.
function jewels.category(request, items_tab, sockets)
	local text, description = sample_of(request)
	if not text then
		return nil, description
	end
	local sample = new("Item"):Item(text)
	local fitting = tablex.filter(sockets, function(socket)
		return items_tab:IsItemValidForSlot(sample, socket)
	end)
	if not tablex.find(fitting, request.slot) then
		return invalid("'" .. request.slot .. "' does not take " .. description .. "; sockets that do: "
			.. (#fitting > 0 and table.concat(fitting, ", ") or "none"))
	end
	return request.special and "AnyJewel" or request.jewelType .. "Jewel"
end

return jewels
