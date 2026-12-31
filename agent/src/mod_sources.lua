-- What the files that PoB makes its trade table (Data/QueryMods.lua) from say of the mods:
-- which item categories each one can appear on, since that table misses some mods and many
-- categories, and which mods have the stat hashes that the trade site uses.
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")
local utils = require("pl.utils")

local mod_sources = {}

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

function mod_sources.category_of(base)
	local category = category_of_type[base.type .. ": " .. (base.subType or "")]
	if category == nil then
		category = category_of_type[base.type]
	end
	return category
end

-- How the trade site starts the id of a mod of each kind, before the mod's hash.
local id_prefixes = {
	explicit = "explicit.stat_",
	implicit = "implicit.stat_",
	rune = "rune.stat_",
	corrupted = "enchant.stat_",
}

-- The id on the trade site of the mod of a kind with the stat hash. Not every one exists there.
function mod_sources.trade_id(kind, hash)
	return id_prefixes[kind] .. hash
end

-- Whether the trade id is that of an explicit mod.
function mod_sources.is_explicit(trade_id)
	return trade_id:find("explicit.", 1, true) == 1
end

-- The stat hash of a mod of an item, given as the site does, or nil when it has none. It is a
-- number, as in PoB's files.
function mod_sources.hash_of(site_mod)
	return type(site_mod.hash) == "string" and tonumber(site_mod.hash:match("stat_(%d+)")) or nil
end

local shields = { "Buckler", "CrestShield", "Targe", "TowerShield" }

-- The categories that contain others, with the ones they contain.
mod_sources.members_of_category = {
	["1HWeapon"] = { "1HAxe", "1HMace", "1HSword", "Claw", "Dagger", "Flail", "Sceptre", "Spear", "Wand" },
	["2HWeapon"] = { "2HAxe", "2HMace", "2HSword", "Bow", "Crossbow", "Quarterstaff", "Staff", "Talisman", "Trap" },
	Shield = shields,
	AnyJewel = { "BaseJewel", "RadiusJewel" },
}

-- Whether an item of the base is of the category or of one that it contains.
function mod_sources.is_in_category(base, category)
	local found = mod_sources.category_of(base)
	return found == category or tablex.find(mod_sources.members_of_category[category] or {}, found) ~= nil
end

-- The rune slots whose categories QueryMods lacks, in full or in part.
local categories_of_slot = {
	armour = shields,
	shield = shields,
	gloves = { "Gloves" },
}

-- The files with the mods that bases roll, how those mods get on an item, and the one type of base
-- each file is for, if it is not for all of them.
local rolled_mods = {
	{ file = "ModItem", origin = "normal" },
	{ file = "ModVeiled", origin = "desecrated" },
	{ file = "ModBloodmarked", origin = "bloodmarked" },
	{ file = "ModCorrupted", origin = "corrupted" },
	{ file = "ModJewel", origin = "normal", base_type = "Jewel" },
	{ file = "ModFlask", origin = "normal", base_type = "Flask" },
	{ file = "ModCharm", origin = "normal", base_type = "Charm" },
}
local kind_of_type = {
	Prefix = "explicit",
	Suffix = "explicit",
	Corrupted = "corrupted",
	SpecialCorrupted = "corrupted",
}
local affix_of_type = { Prefix = "prefix", Suffix = "suffix" }

-- Whether the mod is a prefix or a suffix, or nil when PoB does not tell, as for a corruption.
function mod_sources.affix_of(mod)
	return affix_of_type[mod.type]
end

local base_files = tablex.imap(function(name)
	return "Bases/" .. name
end, {
	"amulet", "axe", "belt", "body", "boots", "bow", "buckler", "claw", "crestshield", "crossbow", "dagger",
	"flail", "flask", "focus", "gloves", "helmet", "jewel", "mace", "quarterstaff", "quiver", "ring", "sceptre",
	"spear", "staff", "sword", "talisman", "targe", "towershield", "traptool", "wand",
})

-- The PoB data files that the functions below need, for loader.data().
mod_sources.files = { "ModItemExclusive", "ModRunes" }
tablex.insertvalues(mod_sources.files, base_files)
for _, source in ipairs(rolled_mods) do
	table.insert(mod_sources.files, source.file)
end

-- The file of the essences, which only each_essence_mod() needs.
mod_sources.essence_file = "Essence"

-- A mod rolls on a base when the first of its weight keys that the base has as
-- a tag has a weight above zero. `base_type` is the one that the file of the mod is for, if any.
local function can_roll(mod, base, base_type)
	if base_type and base.type ~= base_type then
		return false
	end
	for position, key in ipairs(mod.weightKey) do
		if base.tags[key] then
			return mod.weightVal[position] > 0
		end
	end
	return false
end

-- Calls add(kind, mod, base_type, origin) for each mod that bases roll and a trade id can tell: one
-- of an unknown type or without trade hashes is skipped.
local function each_rolled_mod(data, add)
	for _, source in ipairs(rolled_mods) do
		for _, mod in pairs(data[source.file]) do
			if kind_of_type[mod.type] and mod.tradeHashes then
				add(kind_of_type[mod.type], mod, source.base_type, source.origin)
			end
		end
	end
end

-- Calls add(kind, mod, origin) for each mod that can roll on the base, one of PoB's, but those
-- that each_rolled_mod() skips. `data` holds the files, by name.
function mod_sources.each_on_base(data, base, add)
	each_rolled_mod(data, function(kind, mod, base_type, origin)
		if can_roll(mod, base, base_type) then
			add(kind, mod, origin)
		end
	end)
end

-- A set with every category.
local every_category = setmetatable({}, {
	__index = function(_, category)
		return category and true
	end,
})

-- Every base, by PoB's id.
local function all_bases(data)
	local bases = {}
	for _, file in ipairs(base_files) do
		data[file](bases)
	end
	return bases
end

-- The bases of each category in `wanted`, a set.
local function bases_by_category(data, wanted)
	local bases = all_bases(data)
	local by_category = {}
	for _, base in pairs(bases) do
		local category = mod_sources.category_of(base)
		if wanted[category] then
			by_category[category] = by_category[category] or {}
			table.insert(by_category[category], base)
		end
	end
	return by_category
end

-- The categories of the items that take an anoint: every amulet, and the Raven-Touched
-- uniques, which are body armour, gloves and helmets.
mod_sources.anoint_categories = { "Amulet", "Chest", "Gloves", "Helmet" }

-- Whether the trade id is that of an anoint, the enchantment that allocates a passive skill.
function mod_sources.is_anoint(trade_id)
	return trade_id:match("^enchant%.stat_2954116742|%d+$") ~= nil
end

-- The trade hashes of each line of the mods that no base rolls, as the keys of a table, each
-- with the lines of its mod. A base has only the text of its implicit mods: their hashes are
-- those of the same line here. Lines that grant a skill have none.
function mod_sources.hashes_of_lines(data)
	local hashes = {}
	for _, mod in pairs(data.ModItemExclusive) do
		for hash, lines in pairs(mod.tradeHashes or {}) do
			for _, line in ipairs(lines) do
				hashes[line] = hashes[line] or {}
				hashes[line][hash] = lines
			end
		end
	end
	return hashes
end

-- The line without its numbers, which is the same whatever the mod rolled and whatever its tier.
function mod_sources.wording_of(line)
	return (line:gsub("%s+", " "):gsub("%(%-?[%d.]+%-%-?[%d.]+%)", "#"):gsub("%d+%.?%d*", "#"):gsub("[+-]#", "#"))
end

-- The mods with a line of each wording, as a list for each trade hash that the line has. `data`
-- holds the files, by name.
function mod_sources.mods_by_wording(data)
	local mods = {}
	local function add(mod, line, hash)
		local wording = mod_sources.wording_of(line)
		mods[wording] = mods[wording] or {}
		mods[wording][hash] = mods[wording][hash] or {}
		table.insert(mods[wording][hash], mod)
	end
	local function add_mod(mod)
		for hash, lines in pairs(mod.tradeHashes or {}) do
			for _, line in ipairs(lines) do
				add(mod, line, hash)
			end
			-- PoB joins some of the lines when it reads an item.
			add(mod, table.concat(lines, " "), hash)
		end
	end
	tablex.foreach(data.ModItemExclusive, add_mod)
	mod_sources.each_affix(data, add_mod)
	return mods
end

-- The lines of a mod as they are on an item. A mod of a radius jewel has its own without the start,
-- which tells the passive skills that it changes: only those of its trade hashes have it.
function mod_sources.lines_of(mod)
	local whole = {}
	for _, lines in pairs(mod.tradeHashes) do
		tablex.insertvalues(whole, lines)
	end
	return tablex.imap(function(line)
		if tablex.find(whole, line) then
			return line
		end
		local position = tablex.find_if(whole, function(candidate)
			return stringx.endswith(candidate, line)
		end)
		return position and whole[position] or line
	end, mod)
end

-- The lines of a mod's definition, as the item writes them, or nil when it has none.
function mod_sources.definition_lines(def)
	if type(def) ~= "table" then
		return nil
	end
	if def.tradeHashes then
		local ok, lines = pcall(mod_sources.lines_of, def)
		if ok and #lines > 0 then
			return lines
		end
	end
	local lines = {}
	for index = 1, #def do
		if type(def[index]) == "string" then
			lines[#lines + 1] = def[index]
		end
	end
	return #lines > 0 and lines or nil
end

-- The three functions below call add(kind, hash, category, lines) for each
-- category a mod can appear on.

local function each_rolled(data, by_category, add)
	each_rolled_mod(data, function(kind, mod, base_type)
		for category, bases in pairs(by_category) do
			for _, base in ipairs(bases) do
				if not base.hidden and can_roll(mod, base, base_type) then
					for hash, lines in pairs(mod.tradeHashes) do
						add(kind, hash, category, lines)
					end
					break
				end
			end
		end
	end)
end

local function each_implicit(data, by_category, add)
	local hashes_of_line = mod_sources.hashes_of_lines(data)
	for category, bases in pairs(by_category) do
		for _, base in ipairs(bases) do
			for line in (base.implicit or ""):gmatch("[^\n]+") do
				for hash, lines in pairs(hashes_of_line[line] or {}) do
					add("implicit", hash, category, lines)
				end
			end
		end
	end
end

local function each_rune(data, wanted, add)
	for _, slots in pairs(data.ModRunes) do
		for slot, categories in pairs(categories_of_slot) do
			for hash, lines in pairs(slots[slot] and slots[slot].tradeHashes or {}) do
				for _, category in ipairs(categories) do
					if wanted[category] then
						add("rune", hash, category, lines)
					end
				end
			end
		end
	end
end

-- Calls add(kind, hash, category, lines) for each mod and each category it can
-- appear on, more than once for a mod with several tiers. The lines are the text
-- of that tier, with its range of values. `data` holds the files, by name. `wanted` is the set of
-- the categories to look at, or nil for all of them, which takes much longer.
function mod_sources.each(data, wanted, add)
	wanted = wanted or every_category
	local by_category = bases_by_category(data, wanted)
	each_rolled(data, by_category, add)
	each_implicit(data, by_category, add)
	each_rune(data, wanted, add)
end

-- Calls add(mod) for each mod with trade hashes that bases roll. `data` holds the files, by
-- name.
function mod_sources.each_affix(data, add)
	for _, source in ipairs(rolled_mods) do
		for _, mod in pairs(data[source.file]) do
			if mod.tradeHashes then
				add(mod)
			end
		end
	end
end

-- Calls add(kind, mod, origin, bases) for each mod that some of the bases roll, with those that do.
function mod_sources.each_on_bases(data, bases, add)
	each_rolled_mod(data, function(kind, mod, base_type, origin)
		local rolling = tablex.filter(bases, function(base)
			return can_roll(mod, base, base_type)
		end)
		if #rolling > 0 then
			add(kind, mod, origin, rolling)
		end
	end)
end

-- The bases of the category, one that contains others included, without those that PoB hides, and
-- the set of those among them that were prizes of old races, such as the Golden Shield.
function mod_sources.bases_of(data, category)
	local bases, prizes = {}, {}
	for id, base in pairs(all_bases(data)) do
		if not base.hidden and mod_sources.is_in_category(base, category) then
			bases[#bases + 1] = base
			prizes[base] = (base.tags.demigods or id:find("Demigod", 1, true)) and true or nil
		end
	end
	return bases, prizes
end

-- The types of base that PoB's file of essences names in another way.
local type_of_essence_key = {
	CrestShield = "Crest Shield",
	TowerShield = "Tower Shield",
	TrapTool = "Trap",
	Warstaff = "Quarterstaff",
}

-- Calls add(id, essence, base_type) for each mod that an essence puts on a type of base. `data`
-- holds the files, by name, with mod_sources.essence_file.
local function each_essence_id(data, add)
	for _, essence in pairs(data[mod_sources.essence_file] or {}) do
		for key, id in pairs(essence.mods or {}) do
			add(id, essence, type_of_essence_key[key] or key)
		end
	end
end

-- The definitions of every mod an item can have, by id: those that bases roll, those of an
-- essence and those of a unique item.
function mod_sources.definitions(data)
	local definitions = {}
	local function add(id, def)
		definitions[id] = definitions[id] or def
	end
	for _, source in ipairs(rolled_mods) do
		for id, def in pairs(data[source.file] or {}) do
			add(id, def)
		end
	end
	for id, def in pairs(data.ModItemExclusive or {}) do
		add(id, def)
	end
	return definitions
end

-- How the mod with the id gets on the base, or nil when PoB's data does not tell it for certain:
-- when it can roll normally on the base and an essence can also give it, normal wins, since a tier
-- that is both normal and of an essence is normal.
function mod_sources.origin_on_base(data, id, base)
	local origins = {}
	for _, source in ipairs(rolled_mods) do
		local file = data[source.file] or {}
		local mod = file[id]
		if mod and can_roll(mod, base, source.base_type) then
			origins[source.origin] = true
		end
	end
	each_essence_id(data, function(mod_id, _, base_type)
		if mod_id == id and base_type == base.type then
			origins.essence = true
		end
	end)
	if origins.normal then
		origins.essence = nil
	end
	local found, count = nil, 0
	for origin in pairs(origins) do
		found, count = origin, count + 1
	end
	return count == 1 and found or nil
end

-- Calls add(mod, name, base_type, category) for each mod that an essence, by its name, puts on
-- the bases of a type. One that is in none of the files is skipped. `data` holds the files, by
-- name, with mod_sources.essence_file.
function mod_sources.each_essence_mod(data, add)
	local function find(id)
		for _, source in ipairs(rolled_mods) do
			if data[source.file][id] then
				return data[source.file][id]
			end
		end
		return data.ModItemExclusive[id]
	end
	each_essence_id(data, function(id, essence, base_type)
		local mod = find(id)
		local category = mod_sources.category_of({ type = base_type })
		if category and mod and mod.tradeHashes then
			add(mod, essence.name, base_type, category)
		end
	end)
end

-- The affixes that an item of the base can have, each with its `def`, `side`, `origin` and `lines`. One
-- that an essence gives too is there only as the one that the base rolls. `data` holds the files, by
-- name, with mod_sources.essence_file.
function mod_sources.affixes_on_base(data, base)
	local affixes, seen = {}, {}
	local function add(def, origin)
		local side, lines = mod_sources.affix_of(def), mod_sources.definition_lines(def)
		local key = side and lines and side .. "\0" .. table.concat(lines, "\n")
		if key and not (origin == "essence" and seen[key]) then
			seen[key] = true
			affixes[#affixes + 1] = { def = def, side = side, origin = origin, lines = lines }
		end
	end
	mod_sources.each_on_base(data, base, function(_, def, origin)
		add(def, origin)
	end)
	mod_sources.each_essence_mod(data, function(def, _, base_type)
		if base_type == base.type then
			add(def, "essence")
		end
	end)
	return affixes
end

-- The mods that the trade site has for a stat of a mod, each with its `id` and `text`: none when
-- it does not have the stat. It has a stat shown as a name, such as "Legacy of (1-14)", as one mod
-- for each name, and those have `is_named` too. `texts` are those of site_texts().
function mod_sources.site_mods(kind, hash, lines, texts)
	local id = mod_sources.trade_id(kind, hash)
	if texts[id] then
		return { { key = id, id = id, text = texts[id] } }
	end
	local pattern = "^" .. utils.escape(mod_sources.wording_of(lines[1])):gsub("#", ".+") .. "$"
	local found = {}
	local number = 1
	while texts[id .. "|" .. number] do
		local text = texts[id .. "|" .. number]
		if text:find(pattern) then
			local named_id = id .. "|" .. number
			found[#found + 1] = { key = named_id, id = named_id, text = text, is_named = true }
		end
		number = number + 1
	end
	return found
end

-- The same for a stat of a mod of an essence, which is told also when the site does not have it:
-- then it has only a `text`, written as the site does, and the same `key` in all of its tiers. The
-- others have their id as the `key`. PoB describes some essences by what they may give, such as
-- "Strength, Dexterity or Intelligence", and not by the mods that they give.
function mod_sources.site_mods_of_essence(hash, lines, texts)
	local found = mod_sources.site_mods("explicit", hash, lines, texts)
	if #found == 0 then
		return { { key = "unlisted " .. hash, text = mod_sources.wording_of(table.concat(lines, "\n")) } }
	end
	return found
end

-- The text of each mod by trade id, as the trade site writes it, from the content
-- of PoB's TradeSiteStats file.
function mod_sources.site_texts(sections)
	local texts = {}
	for _, section in ipairs(sections) do
		for _, entry in ipairs(section.entries) do
			texts[entry.id] = texts[entry.id] or entry.text
		end
	end
	return texts
end

return mod_sources
