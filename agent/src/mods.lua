-- Finds trade mods by their text in the table PoB weighs its trade searches
-- with (Data/QueryMods.lua): the id the trade site uses for each mod and the
-- item categories the mod can appear on.
local mods = {}

-- PoB's groups of mods and the kind each one is printed as. The mods of the
-- special unique jewels are explicit mods too, and some are also in Explicit
-- under the same id. AllocatesXEnchant stays out: an anoint is none of these
-- kinds, and PoB does not offer it as a required or blocked mod either.
local kinds = {
	Explicit = "explicit",
	HeartOfTheWell = "explicit",
	AgainstTheDarkness = "explicit",
	PaleSovereignsDemand = "explicit",
	Implicit = "implicit",
	Rune = "rune",
	Corrupted = "corrupted",
}

-- Beside its own fields, an entry has one field per item category, holding the
-- range of values the mod has there.
local function is_category(value)
	return type(value) == "table" and value.min ~= nil and value.max ~= nil
end

local function sorted_keys(set)
	local keys = {}
	for key in pairs(set) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	return keys
end

-- One entry per trade id, with its categories as a set, and the set of all
-- the categories in the data.
local function index(query_mods)
	local by_id, all_categories = {}, {}
	for group, kind in pairs(kinds) do
		for _, entry in pairs(query_mods[group]) do
			local id = entry.tradeMod.id
			by_id[id] = by_id[id] or { text = entry.tradeMod.text, kind = kind, categories = {} }
			for key, value in pairs(entry) do
				if is_category(value) then
					by_id[id].categories[key] = true
					all_categories[key] = true
				end
			end
		end
	end
	return by_id, all_categories
end

-- Every word must be somewhere in the text, also as part of a longer word:
-- "resist" finds "Resistance".
local function has_words(text, words)
	text = text:lower()
	for word in words:lower():gmatch("%S+") do
		if not text:find(word, 1, true) then
			return false
		end
	end
	return true
end

-- The mods whose text has all the given words, ordered by text; with a
-- category, only those that can appear on it. A mod PoB knows no category for
-- has an empty list of categories.
function mods.search(query_mods, words, category)
	local by_id, all_categories = index(query_mods)
	if category and not all_categories[category] then
		return nil, {
			code = "unknown_category",
			message = "unknown category '" .. category .. "'; categories: "
				.. table.concat(sorted_keys(all_categories), ", "),
		}
	end
	local found = {}
	for id, mod in pairs(by_id) do
		if (not category or mod.categories[category]) and has_words(mod.text, words) then
			found[#found + 1] = {
				tradeId = id,
				text = mod.text,
				kind = mod.kind,
				categories = sorted_keys(mod.categories),
			}
		end
	end
	table.sort(found, function(a, b)
		if a.text ~= b.text then
			return a.text < b.text
		end
		return a.tradeId < b.tradeId
	end)
	return found
end

return mods
