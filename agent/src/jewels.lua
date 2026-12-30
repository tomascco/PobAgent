-- The jewels that PoB's query generator can search for: the types of common jewel and the
-- special ones, which are unique jewels that it searches for by name.
-- luacheck: globals new
local tablex = require("pl.tablex")

local jewels = {}

-- The types that PoB's trade pane offers for a jewel socket. The generator takes no other.
jewels.types = { "Base", "Radius" }

-- Some sockets of items take only one base.
local bases_of_type = {
	Base = { "Diamond", "Ruby", "Emerald", "Sapphire" },
	Radius = { "Time-Lost Diamond", "Time-Lost Ruby", "Time-Lost Emerald", "Time-Lost Sapphire" },
}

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

-- What is wrong with the fields of a request for a jewel, if anything.
local function check_fields(request)
	local special = request.special and specials[tablex.find(jewels.special_names, request.special.itemName)]
	if request.unique then
		return "'unique' is not for a jewel socket; use 'special', with one of: "
			.. table.concat(jewels.special_names, ", ")
	elseif special and request.jewelType then
		return "'jewelType' does not go with 'special'"
	elseif special and special.corrupted and not request.includeCorrupted then
		return "'includeCorrupted' cannot be false for '" .. special.name .. "', which is always corrupted"
	elseif not special and not request.jewelType then
		return "missing field 'jewelType' for '" .. request.slot .. "'; types: " .. table.concat(jewels.types, ", ")
	end
end

-- An item of each base that the jewel asked for can have, to ask PoB where they fit.
local function samples_of(request)
	if request.special then
		local special = specials[tablex.find(jewels.special_names, request.special.itemName)]
		return { new("Item"):Item("Rarity: UNIQUE\n" .. special.name .. "\n" .. special.base) }
	end
	return tablex.imap(function(base)
		return new("Item"):Item("Rarity: RARE\nSample\n" .. base)
	end, bases_of_type[request.jewelType])
end

-- The generator's item category for the jewel that the request asks for in its slot, a jewel
-- socket, or nil and the error. `sockets` are the names of the sockets that can be searched.
function jewels.category(request, items_tab, sockets)
	local message = check_fields(request)
	if message then
		return invalid(message)
	end
	local samples = samples_of(request)
	local fitting = tablex.filter(sockets, function(socket)
		return tablex.find_if(samples, function(sample)
			return items_tab:IsItemValidForSlot(sample, socket)
		end)
	end)
	if not tablex.find(fitting, request.slot) then
		local wanted = request.special and "the 'special' '" .. request.special.itemName .. "'"
			or "the 'jewelType' '" .. request.jewelType .. "'"
		return invalid("'slot' '" .. request.slot .. "' does not take " .. wanted .. "; sockets that do: "
			.. (#fitting > 0 and table.concat(fitting, ", ") or "none"))
	end
	return request.special and "AnyJewel" or request.jewelType .. "Jewel"
end

return jewels
