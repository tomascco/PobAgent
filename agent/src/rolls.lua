-- What an item rolled, as the trade site filters by it. The site compares the values that it shows
-- in the item, also those that a catalyst raised: the weights in its recorded answers add up to them.
-- luacheck: globals escapeGGGString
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

-- The words that say which way the number before them goes, each with its opposite.
local opposites = {
	increased = "reduced", reduced = "increased",
	more = "less", less = "more",
	faster = "slower", slower = "faster",
	additional = "fewer", fewer = "additional",
}

-- The value with the sign that it has in the site's text of the stat, such as "#% reduced Flask
-- Charges used": an item may have it as increased, and the site then shows the value there as
-- negative. Returns nil when the line has one of those words and the site's text has neither it nor
-- its opposite, or is not known. PoB's findTradeHash says the sign too, but the wrong one for the
-- resistances of Morior Invictus.
local function signed(value, line, site_text)
	local word = line:match("%d%%? (%a+)")
	local opposite = opposites[word]
	if not opposite then
		return value
	end
	local site_word = site_text and site_text:match("#%%? (%a+)")
	if site_word == word then
		return value
	end
	return site_word == opposite and -value or nil
end

-- The value of the mod, or nil when it is the same on every item or cannot be told for certain.
-- `helpers` are PoB's for the trade, and `site_text` is the site's text of the stat, if known.
local function value_of(helpers, site_mod, site_text)
	local ranges = ranges_of(site_mod)
	local varies = tablex.find_if(ranges, function(range)
		return range.min ~= range.max
	end)
	local line = escapeGGGString(site_mod.description)
	local _, numbers = line:gsub("%d+%.?%d*", "")
	if not varies or numbers ~= #ranges then
		return nil
	elseif #ranges > 1 then
		-- Only of a line such as "3 to 8", which the site takes as the middle of the two.
		return helpers.modLineValue(line, true)
	end
	return signed(helpers.modLineValue(line), line, site_text)
end

-- The filters, as a query has them, for the implicit and the explicit mods of an item, as the site
-- gives it. A stat that more than one mod of a kind has is left out: the site compares their sum.
-- `site_texts` are those of mod_sources.site_texts().
function rolls.filters(helpers, site_texts, item)
	local filters = {}
	local function add(kind, site_mods)
		site_mods = site_mods or {}
		local hashes = tablex.imap(function(site_mod)
			return mod_sources.hash_of(site_mod) or false
		end, site_mods)
		local counts = tablex.count_map(hashes)
		for index, site_mod in ipairs(site_mods) do
			local hash = hashes[index]
			if hash and counts[hash] == 1 then
				local id = mod_sources.trade_id(kind, hash)
				local value = value_of(helpers, site_mod, site_texts[id])
				if value then
					filters[#filters + 1] = { id = id, value = { min = value, max = value } }
				end
			end
		end
	end
	add("implicit", item.implicitMods)
	add("explicit", item.explicitMods)
	return filters
end

return rolls
