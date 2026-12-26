-- Finds trade mods by their text in the table PoB weighs its trade searches
-- with (Data/QueryMods.lua): the id the trade site uses for each mod and the
-- item categories the mod can appear on. That table misses some categories,
-- which are filled in from the files PoB makes it from.
local tablex = require("pl.tablex")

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

-- The bases PoB fails to match when it makes QueryMods: it looks for the types
-- "Targe" and "Staff: Warstaff", but files them as "Targe: Armour/Evasion" and
-- "Quarterstaff". The mods that roll on them lack these categories there.
local shield_bases = {
	["Bases/targe"] = { "Targe", "Shield" },
	["Bases/towershield"] = { "TowerShield", "Shield" },
	["Bases/crestshield"] = { "CrestShield", "Shield" },
	["Bases/buckler"] = { "Buckler", "Shield" },
}
local unmatched_bases = tablex.union(shield_bases, {
	["Bases/quarterstaff"] = { "Quarterstaff", "2HWeapon" },
})

local rolled_mods = { "ModItem", "ModVeiled", "ModBloodmarked", "ModCorrupted" }
local groups_of_type = {
	Prefix = "Explicit",
	Suffix = "Explicit",
	Corrupted = "Corrupted",
	SpecialCorrupted = "Corrupted",
}

-- The PoB data files that search() needs, for loader.data().
mods.files = tablex.keys(unmatched_bases)
tablex.insertvalues(mods.files, rolled_mods)
tablex.insertvalues(mods.files, { "QueryMods", "ModRunes" })

-- Beside its own fields, an entry has one field per item category, holding the
-- range of values the mod has there.
local function is_category(value)
	return type(value) == "table" and value.min ~= nil and value.max ~= nil
end

local function sorted_keys(set)
	local keys = tablex.keys(set)
	table.sort(keys)
	return keys
end

-- A mod rolls on a base when the first of its weight keys that the base has as
-- a tag has a weight above zero.
local function can_roll(mod, base)
	for position, key in ipairs(mod.weightKey) do
		if base.tags[key] then
			return mod.weightVal[position] > 0
		end
	end
	return false
end

-- Calls add(group, hash, category) for each category missing from QueryMods.
-- A mod of a type in no group, or without trade hashes, has no entry there to
-- fill in, so it is skipped.
local function each_missing(data, add)
	local function add_all(group, mod, categories)
		if not group or not mod.tradeHashes then
			return
		end
		for hash in pairs(mod.tradeHashes) do
			for _, category in ipairs(categories) do
				add(group, tostring(hash), category)
			end
		end
	end

	for file, categories in pairs(unmatched_bases) do
		local bases = {}
		data[file](bases)
		for _, mod_file in ipairs(rolled_mods) do
			for _, mod in pairs(data[mod_file]) do
				for _, base in pairs(bases) do
					if not base.hidden and can_roll(mod, base) then
						add_all(groups_of_type[mod.type], mod, categories)
					end
				end
			end
		end
	end

	-- The runes for any armour or any shield are under Shield only.
	for _, slots in pairs(data.ModRunes) do
		for _, slot in ipairs({ "armour", "shield" }) do
			if slots[slot] then
				for _, categories in pairs(shield_bases) do
					add_all("Rune", slots[slot], categories)
				end
			end
		end
	end
end

-- One entry per trade id, with its categories as a set, and the set of all
-- the categories in the data.
local function index(data)
	local query_mods = data.QueryMods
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
	each_missing(data, function(group, hash, category)
		local entry = query_mods[group][hash]
		if entry then
			by_id[entry.tradeMod.id].categories[category] = true
			all_categories[category] = true
		end
	end)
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
function mods.search(data, words, category)
	local by_id, all_categories = index(data)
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
