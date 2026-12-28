-- Reads the JSON request of `simulate`: checks each field and brings the listings that it names.
-- What only PoB can tell, such as whether a slot or a rune exists, is checked in simulation.lua.
local checks = require("checks")
local saved_result = require("saved_result")

local simulate_request = {}

local list_of, object_of, non_empty, whole = checks.list_of, checks.object_of, checks.non_empty, checks.whole
local text = checks.text

local names = list_of(text)

local item_fields = {
	slot = text,
	item = text,
	listing = object_of({ result = text, position = whole(1) }, { "result", "position" }),
	empty = function(value, name)
		return value ~= true and "'" .. name .. "' must be true" or nil
	end,
	runes = names,
	quality = whole(0, 100),
	anoints = names,
	addMods = non_empty(names, "mod"),
	removeMods = non_empty(names, "text"),
}

local gem_fields = {
	gem = text,
	["in"] = text,
	level = whole(1),
	quality = whole(0, 100),
	enabled = checks.boolean,
}

local all_fields = {}
for field, check in pairs(item_fields) do
	all_fields[field] = check
end
for field, check in pairs(gem_fields) do
	all_fields[field] = check
end

local change = object_of(all_fields, {})
local item_change, gem_change = object_of(item_fields, { "slot" }), object_of(gem_fields, { "gem" })

-- The change with its fields, which have to go together.
local function check_change(value, name)
	local message = change(value, name)
	if message then
		return message
	end
	local has_gem_field = value.gem ~= nil or value["in"] ~= nil or value.level ~= nil or value.enabled ~= nil
	if has_gem_field then
		if value.slot ~= nil then
			return "'" .. name .. "' has both 'slot' and 'gem'"
		end
		for field in pairs(value) do
			if not gem_fields[field] then
				return "unknown field '" .. name .. "." .. field .. "' for a gem change"
			end
		end
		message = gem_change(value, name)
		if message then
			return message
		end
		local count = 0
		for field in pairs(value) do
			if field ~= "gem" and field ~= "in" then
				count = count + 1
			end
		end
		if count == 0 then
			return "'" .. name .. "' changes nothing: it has no 'level', 'quality' or 'enabled'"
		end
		return nil
	end
	message = item_change(value, name)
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

local request_fields = { changes = non_empty(list_of(check_change), "change") }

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
