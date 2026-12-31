-- Finds trade mods by their text in the table PoB weighs its trade searches
-- with (Data/QueryMods.lua): the id the trade site uses for each mod and the
-- item categories the mod can appear on. That table misses some mods and many
-- categories, which mod_sources fills in.
local mod_sources = require("mod_sources")
local mod_tiers = require("mod_tiers")
local tablex = require("pl.tablex")

local mods = {}

-- PoB's groups of mods and the kind each one is printed as. The mods of the
-- special unique jewels are explicit mods too, and some are also in Explicit
-- under the same id. An anoint is the enchantment of AllocatesXEnchant.
local kinds = {
	Explicit = "explicit",
	HeartOfTheWell = "explicit",
	AgainstTheDarkness = "explicit",
	PaleSovereignsDemand = "explicit",
	Implicit = "implicit",
	Rune = "rune",
	Corrupted = "corrupted",
	AllocatesXEnchant = "anoint",
}

-- The kinds of the mods that have tiers.
local has_tiers = { explicit = true, corrupted = true }

-- The PoB data files that search() needs, for loader.data().
mods.files = tablex.insertvalues({ "QueryMods", "TradeSiteStats", mod_sources.essence_file }, mod_sources.files)

-- Beside its own fields, an entry has one field per item category, holding the
-- range of values the mod has there.
local function is_category_range(value)
	return type(value) == "table" and value.min ~= nil and value.max ~= nil
end

local function sorted_keys(set)
	local keys = tablex.keys(set)
	table.sort(keys)
	return keys
end

-- One entry per mod, by the `key` that mod_sources.site_mods() gives it, which is its trade id
-- when it has one, with its categories as a set, and the set of all the categories in the data.
local function index(data, texts)
	local by_key = {}
	for group, kind in pairs(kinds) do
		for _, entry in pairs(data.QueryMods[group]) do
			local id = entry.tradeMod.id
			by_key[id] = by_key[id] or { id = id, text = entry.tradeMod.text, kind = kind, categories = {} }
			for key, value in pairs(entry) do
				if is_category_range(value) then
					by_key[id].categories[key] = true
				end
			end
		end
	end

	local function add(kind, site_mods, category)
		for _, site_mod in ipairs(site_mods) do
			local key = site_mod.key
			by_key[key] = by_key[key] or { id = site_mod.id, text = site_mod.text, kind = kind, categories = {} }
			by_key[key].categories[category] = true
		end
	end
	-- Two mods can share a line, such as a local and a global one. The hash that
	-- does not exist in this kind has no id on the site.
	mod_sources.each(data, nil, function(kind, hash, category, lines)
		add(kind, mod_sources.site_mods(kind, hash, lines, texts), category)
	end)
	mod_sources.each_essence_mod(data, function(mod, _, _, category)
		for hash, lines in pairs(mod.tradeHashes) do
			add("explicit", mod_sources.site_mods_of_essence(hash, lines, texts), category)
		end
	end)

	local anoint_categories = mod_sources.anoint_categories
	for _, mod in pairs(by_key) do
		if mod.kind == "anoint" then
			for _, category in ipairs(anoint_categories) do
				mod.categories[category] = true
			end
		end
	end

	local all_categories = {}
	for _, mod in pairs(by_key) do
		for category, members in pairs(mod_sources.members_of_category) do
			for _, member in ipairs(members) do
				if mod.categories[member] then
					mod.categories[category] = true
				end
			end
		end
		tablex.update(all_categories, mod.categories)
	end
	return by_key, all_categories
end

-- The explicit mods on the trade site that are not in the index, most of them of unique items.
local function add_site_only(by_key, texts)
	for id, text in pairs(texts) do
		if not by_key[id] and mod_sources.is_explicit(id) then
			by_key[id] = { id = id, text = text, kind = "explicit", categories = {}, is_site_only = true }
		end
	end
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
-- category, only those that can appear on it, with their tiers there. A mod PoB knows no category
-- for has an empty list of categories; those that only the trade site lists are the last ones,
-- and are not on any category.
function mods.search(data, words, category)
	local texts = mod_sources.site_texts(data.TradeSiteStats)
	local by_key, all_categories = index(data, texts)
	if category and not all_categories[category] then
		return nil, {
			code = "unknown_category",
			message = "unknown category '" .. category .. "'; categories: "
				.. table.concat(sorted_keys(all_categories), ", "),
		}
	end
	local tiers
	if category then
		tiers = mod_tiers.on_category(data, category, texts)
	else
		add_site_only(by_key, texts)
	end
	local found = {}
	for key, mod in pairs(by_key) do
		if (not category or mod.categories[category]) and has_words(mod.text, words) then
			found[#found + 1] = { key = key, mod = mod }
		end
	end
	table.sort(found, function(a, b)
		if a.mod.is_site_only ~= b.mod.is_site_only then
			return not a.mod.is_site_only
		elseif a.mod.text ~= b.mod.text then
			return a.mod.text < b.mod.text
		end
		return a.key < b.key
	end)
	return tablex.imap(function(entry)
		local mod = entry.mod
		return {
			tradeId = mod.id,
			text = mod.text,
			kind = mod.kind,
			categories = sorted_keys(mod.categories),
			tiers = tiers and has_tiers[mod.kind] and (tiers[entry.key] or {}) or nil,
		}
	end, found)
end

return mods
