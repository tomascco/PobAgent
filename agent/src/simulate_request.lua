-- Reads the JSON request of `simulate`: checks each field and brings the listings that it names.
-- What only PoB can tell, such as whether a slot or a rune exists, is checked in simulation.lua.
local checks = require("checks")
local saved_result = require("saved_result")

local simulate_request = {}

local text, list_of, object_of, whole = checks.text, checks.list_of, checks.object_of, checks.whole

local names = list_of(text)

-- A list that cannot be empty, of what `noun` says.
local function some(check, noun)
	return function(value, name)
		return check(value, name) or (#value == 0 and "'" .. name .. "' must have at least one " .. noun or nil)
	end
end

local change_fields = {
	slot = text,
	item = text,
	listing = object_of({ result = text, position = whole(1) }, { "result", "position" }),
	empty = function(value, name)
		return value ~= true and "'" .. name .. "' must be true" or nil
	end,
	runes = names,
	quality = whole(0, 100),
	anoints = names,
	addMods = some(names, "mod"),
	removeMods = some(names, "text"),
}

local change = object_of(change_fields, { "slot" })

-- The change with its fields, which have to go together.
local function check_change(value, name)
	local message = change(value, name)
	if message then
		return message
	end
	local count = 0
	for _ in pairs(value) do
		count = count + 1
	end
	if count == 1 then
		return "'" .. name .. "' changes nothing: it has only 'slot'"
	elseif value.empty and count > 2 then
		return "'" .. name .. ".empty' goes only with 'slot'"
	elseif value.item and value.listing then
		return "'" .. name .. "' has both 'item' and 'listing'"
	end
end

local request_fields = { changes = some(list_of(check_change), "change") }

-- The request in a file or, with "-", in standard input: its `changes`, in which `listing` is
-- what saved_result.to_equip() returned. Or nil and the error.
function simulate_request.load(source)
	local request, request_err = checks.load(source, request_fields, { "changes" })
	if not request then
		return nil, request_err
	end
	for position, entry in ipairs(request.changes) do
		if entry.listing then
			local listing, listing_err = saved_result.to_equip(entry.listing.result, entry.listing.position)
			if not listing then
				listing_err.message = "'changes[" .. position - 1 .. "].listing': " .. listing_err.message
				return nil, listing_err
			end
			entry.listing = listing
		end
	end
	return request
end

return simulate_request
