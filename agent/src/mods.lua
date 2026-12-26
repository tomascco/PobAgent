-- Finds trade mods by their text in the table PoB weighs its trade searches
-- with (Data/QueryMods.lua): the id the trade site uses for each mod and the
-- item categories the mod can appear on. That table misses some mods and many
-- categories, which are filled in from the files PoB makes it from.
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

-- How the trade site starts the id of a mod of each kind, before the mod's hash.
local id_prefixes = {
	explicit = "explicit.stat_",
	implicit = "implicit.stat_",
	rune = "rune.stat_",
	corrupted = "enchant.stat_",
}

-- The item category of each type of base, or of a type and subtype when they
-- differ, as in tradeCategoryNames of PoB's TradeQueryGenerator. The other types,
-- such as fishing rods, are in no category; `false` says so for a subtype whose
-- type has one.
local category_of_type = {
	Amulet = "Amulet",
	Belt = "Belt",
	["Body Armour"] = "Chest",
	Boots = "Boots",
	Bow = "Bow",
	Buckler = "Buckler",
	Charm = "Charm",
	Claw = "Claw",
	["Crest Shield"] = "CrestShield",
	Crossbow = "Crossbow",
	Dagger = "Dagger",
	Flail = "Flail",
	["Flask: Life"] = "LifeFlask",
	["Flask: Mana"] = "ManaFlask",
	Focus = "Focus",
	Gloves = "Gloves",
	Helmet = "Helmet",
	Jewel = "BaseJewel",
	["Jewel: Radius"] = "RadiusJewel",
	["Jewel: Timeless"] = false,
	["One Hand Axe"] = "1HAxe",
	["One Hand Mace"] = "1HMace",
	["One Hand Sword"] = "1HSword",
	Quarterstaff = "Quarterstaff",
	Quiver = "Quiver",
	Ring = "Ring",
	Sceptre = "Sceptre",
	Spear = "Spear",
	Staff = "Staff",
	Talisman = "Talisman",
	Targe = "Targe",
	["Tower Shield"] = "TowerShield",
	Trap = "Trap",
	["Two Hand Axe"] = "2HAxe",
	["Two Hand Mace"] = "2HMace",
	["Two Hand Sword"] = "2HSword",
	Wand = "Wand",
}

local shields = { "Buckler", "CrestShield", "Targe", "TowerShield" }

-- The categories that contain others, with the ones they contain.
local members_of_category = {
	["1HWeapon"] = { "1HAxe", "1HMace", "1HSword", "Claw", "Dagger", "Flail", "Sceptre", "Spear", "Wand" },
	["2HWeapon"] = { "2HAxe", "2HMace", "2HSword", "Bow", "Crossbow", "Quarterstaff", "Staff", "Talisman", "Trap" },
	Shield = shields,
	AnyJewel = { "BaseJewel", "RadiusJewel" },
}

-- The rune slots whose categories QueryMods lacks, in full or in part.
local categories_of_slot = {
	armour = shields,
	shield = shields,
	gloves = { "Gloves" },
}

-- The files with the mods that bases roll, and the one type of base each file is
-- for, if it is not for all of them.
local rolled_mods = {
	{ file = "ModItem" },
	{ file = "ModVeiled" },
	{ file = "ModBloodmarked" },
	{ file = "ModCorrupted" },
	{ file = "ModJewel", base_type = "Jewel" },
	{ file = "ModFlask", base_type = "Flask" },
	{ file = "ModCharm", base_type = "Charm" },
}
local kind_of_type = {
	Prefix = "explicit",
	Suffix = "explicit",
	Corrupted = "corrupted",
	SpecialCorrupted = "corrupted",
}

local base_files = tablex.imap(function(name)
	return "Bases/" .. name
end, {
	"amulet", "axe", "belt", "body", "boots", "bow", "buckler", "claw", "crestshield", "crossbow", "dagger",
	"flail", "flask", "focus", "gloves", "helmet", "jewel", "mace", "quarterstaff", "quiver", "ring", "sceptre",
	"spear", "staff", "sword", "talisman", "targe", "towershield", "traptool", "wand",
})

-- The PoB data files that search() needs, for loader.data().
mods.files = { "QueryMods", "TradeSiteStats", "ModItemExclusive", "ModRunes" }
tablex.insertvalues(mods.files, base_files)
for _, source in ipairs(rolled_mods) do
	table.insert(mods.files, source.file)
end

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

-- The bases of each category.
local function bases_by_category(data)
	local bases = {}
	for _, file in ipairs(base_files) do
		data[file](bases)
	end
	local by_category = {}
	for _, base in pairs(bases) do
		local category = category_of_type[base.type .. ": " .. (base.subType or "")]
		if category == nil then
			category = category_of_type[base.type]
		end
		if category then
			by_category[category] = by_category[category] or {}
			table.insert(by_category[category], base)
		end
	end
	return by_category
end

-- The three functions below call add(kind, hash, category) for each category a
-- mod can appear on. A mod of an unknown type or without trade hashes cannot be
-- told by a trade id, so it is skipped.

local function each_rolled(data, by_category, add)
	local function add_rolled(mod, base_type)
		for category, bases in pairs(by_category) do
			for _, base in ipairs(bases) do
				if not base.hidden and (not base_type or base.type == base_type) and can_roll(mod, base) then
					for hash in pairs(mod.tradeHashes) do
						add(kind_of_type[mod.type], hash, category)
					end
					break
				end
			end
		end
	end

	for _, source in ipairs(rolled_mods) do
		for _, mod in pairs(data[source.file]) do
			if kind_of_type[mod.type] and mod.tradeHashes then
				add_rolled(mod, source.base_type)
			end
		end
	end
end

-- A base has only the text of its implicit mods; the hashes are those of the
-- mods with the same line. Lines that grant a skill match none.
local function each_implicit(data, by_category, add)
	local hashes_of_line = {}
	for _, mod in pairs(data.ModItemExclusive) do
		for hash, lines in pairs(mod.tradeHashes or {}) do
			for _, line in ipairs(lines) do
				hashes_of_line[line] = hashes_of_line[line] or {}
				hashes_of_line[line][hash] = true
			end
		end
	end
	for category, bases in pairs(by_category) do
		for _, base in ipairs(bases) do
			for line in (base.implicit or ""):gmatch("[^\n]+") do
				for hash in pairs(hashes_of_line[line] or {}) do
					add("implicit", hash, category)
				end
			end
		end
	end
end

local function each_rune(data, add)
	for _, slots in pairs(data.ModRunes) do
		for slot, categories in pairs(categories_of_slot) do
			for hash in pairs(slots[slot] and slots[slot].tradeHashes or {}) do
				for _, category in ipairs(categories) do
					add("rune", hash, category)
				end
			end
		end
	end
end

-- The text of each mod by trade id, as the trade site writes it.
local function site_texts(data)
	local texts = {}
	for _, section in ipairs(data.TradeSiteStats) do
		for _, entry in ipairs(section.entries) do
			texts[entry.id] = texts[entry.id] or entry.text
		end
	end
	return texts
end

-- One entry per trade id, with its categories as a set, and the set of all
-- the categories in the data.
local function index(data)
	local by_id = {}
	for group, kind in pairs(kinds) do
		for _, entry in pairs(data.QueryMods[group]) do
			local id = entry.tradeMod.id
			by_id[id] = by_id[id] or { text = entry.tradeMod.text, kind = kind, categories = {} }
			for key, value in pairs(entry) do
				if is_category_range(value) then
					by_id[id].categories[key] = true
				end
			end
		end
	end

	local texts = site_texts(data)
	-- Two mods can share a line, such as a local and a global one. The hash that
	-- does not exist in this kind has no id on the site.
	local function add(kind, hash, category)
		local id = id_prefixes[kind] .. hash
		if not by_id[id] and texts[id] then
			by_id[id] = { text = texts[id], kind = kind, categories = {} }
		end
		if by_id[id] then
			by_id[id].categories[category] = true
		end
	end
	local by_category = bases_by_category(data)
	each_rolled(data, by_category, add)
	each_implicit(data, by_category, add)
	each_rune(data, add)

	local all_categories = {}
	for _, mod in pairs(by_id) do
		for category, members in pairs(members_of_category) do
			for _, member in ipairs(members) do
				if mod.categories[member] then
					mod.categories[category] = true
				end
			end
		end
		tablex.update(all_categories, mod.categories)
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
