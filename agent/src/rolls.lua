-- What an item rolled, as the trade site filters by it. The site compares the values that it shows
-- in the item, also those that a catalyst raised: the weights in its recorded answers add up to them.
local tablex = require("pl.tablex")
local json = require("json")
local mod_sources = require("mod_sources")

local rolls = {}

-- The ranges that the mod rolled in, each with its `min` and `max`, or none when the site does not
-- say or when they come from more than one affix.
local function ranges_of(site_mod)
	local affixes = json.is_array(site_mod.mods) and site_mod.mods or {}
	if #affixes ~= 1 or not json.is_array(affixes[1].magnitudes) then
		return {}
	end
	return tablex.imap(function(magnitude)
		return { min = tonumber(magnitude.min) or 0, max = tonumber(magnitude.max) or 0 }
	end, affixes[1].magnitudes)
end

-- The value of the mod, or nil when it is the same on every item or cannot be told for certain.
-- `helpers` are PoB's for the trade.
local function value_of(helpers, site_mod)
	local ranges = ranges_of(site_mod)
	local varies = tablex.find_if(ranges, function(range)
		return range.min ~= range.max
	end)
	local _, numbers = site_mod.description:gsub("%d+%.?%d*", "")
	if not varies or numbers ~= #ranges then
		return nil
	elseif #ranges > 1 then
		-- Only of a line such as "3 to 8", which the site takes as the middle of the two.
		return helpers.modLineValue(site_mod.description, true)
	end
	local value, range = helpers.modLineValue(site_mod.description), ranges[1]
	if range.min < 0 and range.max > 0 then
		return nil
	end
	-- The site shows -20% increased as 20% reduced.
	return range.max <= 0 and -math.abs(value) or value
end

-- The filters, as a query has them, for the implicit and the explicit mods of an item, as the site
-- gives it. A stat that more than one mod of a kind has is left out: the site compares their sum.
function rolls.filters(helpers, item)
	local filters = {}
	local function add(kind, site_mods)
		site_mods = site_mods or {}
		local hashes = tablex.imap(function(site_mod)
			return mod_sources.hash_of(site_mod) or false
		end, site_mods)
		local counts = tablex.count_map(hashes)
		for index, site_mod in ipairs(site_mods) do
			local hash, value = hashes[index], value_of(helpers, site_mod)
			if hash and counts[hash] == 1 and value then
				filters[#filters + 1] = { id = mod_sources.trade_id(kind, hash), value = { min = value, max = value } }
			end
		end
	end
	add("implicit", item.implicitMods)
	add("explicit", item.explicitMods)
	return filters
end

return rolls
