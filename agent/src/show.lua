-- Prints what the loaded build has: its equipped items with their mods and its gem groups.
-- It only reads the build; nothing is changed or saved.
-- luacheck: globals itemLib
local tablex = require("pl.tablex")
local checks = require("checks")
local gems = require("gems")
local items = require("items")
local mod_sources = require("mod_sources")
local mod_tiers = require("mod_tiers")
local runes = require("runes")

local show = {}

-- The PoB data files that run() needs, for loader.data().
show.files = { "TradeSiteStats", mod_sources.essence_file }
tablex.insertvalues(show.files, mod_sources.files)

-- The files that hold the mods an item can roll, and how each gets on an item.
local rolled_sources = {
	{ file = "ModItem", origin = "normal" },
	{ file = "ModVeiled", origin = "desecrated" },
	{ file = "ModBloodmarked", origin = "bloodmarked" },
	{ file = "ModCorrupted", origin = "corrupted" },
	{ file = "ModJewel", origin = "normal" },
	{ file = "ModFlask", origin = "normal" },
	{ file = "ModCharm", origin = "normal" },
}

local invalid = checks.invalid

local function text_of(value)
	return type(value) == "string" and value:match("%S") and value or nil
end

-- The lines of a mod's definition, as the item writes them.
local function definition_lines(def)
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

-- The words of each line, without its numbers, as one text that tells a mod from another whose
-- lines only share a stat with it.
local function words_of(lines)
	local words = {}
	for _, line in ipairs(lines) do
		words[#words + 1] = mod_sources.wording_of(line)
	end
	return table.concat(words, "\n")
end

local function words_of_text(text)
	local lines = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = line
	end
	return words_of(lines)
end

-- Every definition of a rolled mod, by id, and the origins that its id has.
local function definitions_of(data)
	local definitions, origins = {}, {}
	for _, source in ipairs(rolled_sources) do
		for id, def in pairs(data[source.file] or {}) do
			definitions[id] = definitions[id] or def
			origins[id] = origins[id] or {}
			origins[id][source.origin] = true
		end
	end
	for id, def in pairs(data.ModItemExclusive or {}) do
		definitions[id] = definitions[id] or def
	end
	return definitions, origins
end

local function unique_origin(origins)
	if not origins then
		return nil
	end
	local found, count = nil, 0
	for origin in pairs(origins) do
		found, count = origin, count + 1
	end
	return count == 1 and found or nil
end

-- The trade site keys under which a definition is listed for each of its stats.
local function trade_keys_of(def, texts)
	local keys = {}
	if type(def) ~= "table" or not def.tradeHashes then
		return keys
	end
	for hash, lines in pairs(def.tradeHashes) do
		for _, site_mod in ipairs(mod_sources.site_mods("explicit", hash, lines, texts)) do
			if not site_mod.is_named then
				keys[site_mod.key] = true
			end
		end
	end
	return keys
end

local function base_matches(tier, base)
	if not tier.bases then
		return true
	end
	for _, name in ipairs(tier.bases) do
		if name == base.name or name == base.type or name == base.subType then
			return true
		end
	end
	return false
end

-- The text of each tier of the mod that the definition is, on the base, in order, and where its
-- own tier is. Nil when the data does not tell it for certain.
local function tier_of(def, side, base, origin, category_tiers, texts)
	if not category_tiers then
		return nil
	end
	local lines = definition_lines(def)
	if not lines then
		return nil
	end
	local wanted_words = words_of(lines)
	local keys = trade_keys_of(def, texts)
	local sorted = tablex.keys(keys)
	table.sort(sorted)
	local tiers, seen = {}, {}
	for _, key in ipairs(sorted) do
		for _, tier in ipairs(category_tiers[key] or {}) do
			if tier.affix == side and tier.origin == origin and base_matches(tier, base)
				and words_of_text(tier.text) == wanted_words then
				local id = table.concat({ tier.text, tier.origin, tostring(tier.essence), tostring(tier.level) }, "\0")
				if not seen[id] then
					seen[id] = true
					tiers[#tiers + 1] = tier
				end
			end
		end
	end
	local full = table.concat(lines, "\n")
	local found, count = nil, 0
	for index, tier in ipairs(tiers) do
		if tier.text == full then
			found, count = index, count + 1
		end
	end
	if count ~= 1 then
		return nil
	end
	return { tier = found, tiers = #tiers, range = tiers[found].text }
end

-- The line on the item that a definition gives, with the range of its affix entry.
local function rendered_line(line, ranges, range)
	if ranges then
		local ok, rendered = pcall(itemLib.applyRange, line, ranges or range)
		if ok then
			return rendered
		end
	end
	return nil
end

-- Which definition and side each explicit mod line of the item belongs to, by matching it with
-- the affix entries of the item. A line whose entry is not certain is left out.
local function assignments_of(item, definitions)
	local entries = { prefix = item.prefixes or {}, suffix = item.suffixes or {} }
	local candidates = {}
	for _, side in ipairs({ "prefix", "suffix" }) do
		for _, entry in ipairs(entries[side]) do
			local id = entry.modId
			if id and id ~= "None" then
				local def = item.affixes and item.affixes[id] or definitions[id]
				local lines = definition_lines(def)
				if lines then
					local ranges
					if entry.range ~= nil then
						local ok, value = pcall(itemLib.getModLineRanges, def, entry.range)
						if ok then
							ranges = value
						end
					end
					for index, line in ipairs(lines) do
						local raw = line
						local rendered = rendered_line(line, ranges and ranges[index], entry.range)
						candidates[#candidates + 1] = {
							side = side, id = id, def = def, raw = raw, rendered = rendered,
						}
					end
				end
			end
		end
	end

	local result = {}
	for _, mod in ipairs(items.mods_of(item)) do
		if mod.list == item.explicitModLines then
			local line = mod.mod_line.line
			local best_score, best = 0, nil
			for _, candidate in ipairs(candidates) do
				local score = 0
				if line == candidate.raw then
					score = 2
				elseif candidate.rendered and line == candidate.rendered then
					score = 1
				end
				if score > 0 then
					if score > best_score then
						best_score, best = score, { candidates = { candidate } }
					elseif score == best_score then
						best.candidates[#best.candidates + 1] = candidate
					end
				end
			end
			if best then
				local only = true
				for _, candidate in ipairs(best.candidates) do
					if candidate.id ~= best.candidates[1].id then
						only = false
						break
					end
				end
				if only then
					result[mod.mod_line] = best.candidates[1]
				end
			end
		end
	end
	return result
end

local function mod_kind(item, mod)
	local mod_line = mod.mod_line
	if not mod.list then
		return "rune"
	elseif mod.list == item.enchantModLines then
		return mod_line.line:match("^Allocates ") and "anoint" or "corrupted"
	elseif mod.list == item.implicitModLines then
		return "implicit"
	end
	return "explicit"
end

-- The limits of the free prefixes and suffixes of a magic or rare item, or nil when the affix of
-- one of its explicit mods is not known.
local function free_affixes(item)
	if item.rarity ~= "MAGIC" and item.rarity ~= "RARE" then
		return nil
	end
	for _, mod in ipairs(items.mods_of(item)) do
		if mod.list == item.explicitModLines and not mod.mod_line.prefix and not mod.mod_line.suffix then
			return nil
		end
	end
	local total = item.affixLimit
	if not total or total == 0 then
		if item.rarity == "MAGIC" then
			total = 2
		elseif item.type == "Jewel" and not (item.base and item.base.subType == "Abyss" and item.corrupted) then
			total = 4
		else
			total = 6
		end
	end
	local function count(list)
		local limit = list.limit or total / 2
		local used = 0
		for _, entry in ipairs(list) do
			if entry.modId ~= "None" then
				used = used + 1
			end
		end
		return math.max(0, limit - used)
	end
	return count(item.prefixes or {}), count(item.suffixes or {})
end

local function item_entry(item, slot_name, context)
	local assignments = assignments_of(item, context.definitions)
	local mods = {}
	local function add_mod(mod, kind)
		local entry = { text = mod.line, kind = kind }
		local mod_line = mod.mod_line
		local affix = mod_line.prefix and "prefix" or mod_line.suffix and "suffix"
		if affix then
			entry.affix = affix
			local assignment = kind == "explicit" and assignments[mod_line]
			if assignment then
				local origin = unique_origin(context.origins[assignment.id])
				if origin then
					entry.origin = origin
					local category = mod_sources.category_of(item.base)
					local tiers = category and context.tiers(category)
					local tier = tiers and tier_of(assignment.def, affix, item.base, origin, tiers, context.texts)
					if tier then
						entry.tier = tier.tier
						entry.tiers = tier.tiers
						entry.range = tier.range
					end
				end
			end
		end
		mods[#mods + 1] = entry
	end
	for _, mod in ipairs(items.rune_mods_of(item)) do
		add_mod(mod, "rune")
	end
	for _, mod in ipairs(items.mods_of(item)) do
		add_mod(mod, mod_kind(item, mod))
	end
	local entry = {
		slot = slot_name,
		name = item.name,
		base = item.baseName,
		rarity = item.rarity,
		itemLevel = item.itemLevel,
		quality = item.quality or 0,
		corrupted = item.corrupted == true,
		runes = runes.of(item),
		mods = mods,
	}
	local free_prefixes, free_suffixes = free_affixes(item)
	if free_prefixes then
		entry.freePrefixes = free_prefixes
		entry.freeSuffixes = free_suffixes
	end
	return entry
end

local function description_of(effect)
	if type(effect) == "table" and type(effect.description) == "string" and effect.description:match("%S") then
		return effect.description
	end
	return nil
end

local function grants_of(gem)
	local grants = {}
	local data = gem.gemData
	if not data then
		return grants
	end
	for _, effect in ipairs(data.additionalGrantedEffects or {}) do
		local name = type(effect) == "table" and text_of(effect.name)
		if name then
			local grant = { name = name }
			local description = description_of(effect)
			if description then
				grant.description = description
			end
			grants[#grants + 1] = grant
		end
	end
	return grants
end

local function gem_entry(gem)
	local effect = gems.effect_of(gem)
	local entry = {
		name = gems.gem_name(gem),
		level = gem.level,
		quality = gem.quality or 0,
		enabled = gem.enabled == true,
		support = effect ~= nil and effect.support == true,
	}
	local description = description_of(effect)
	if description then
		entry.description = description
	end
	local grants = grants_of(gem)
	if #grants > 0 then
		entry.grants = grants
	end
	return entry
end

local function gem_groups(build)
	local skills_tab = build.skillsTab
	local main_index = skills_tab.build and skills_tab.build.mainSocketGroup
	local groups = {}
	for index, group in ipairs(skills_tab.socketGroupList) do
		local entry = { enabled = group.enabled == true }
		if index == main_index then
			entry.mainSkill = true
		end
		local slot = text_of(group.slot)
		if slot then
			entry.slot = slot
		end
		local source = text_of(group.source)
		if source then
			entry.source = source
		end
		entry.gems = tablex.imap(gem_entry, group.gemList or {})
		groups[#groups + 1] = entry
	end
	return groups
end

local function run(build, slot_name, mod_files)
	local definitions, origins = definitions_of(mod_files)
	local texts = mod_sources.site_texts(mod_files.TradeSiteStats)
	local cached_tiers = {}
	local context = {
		definitions = definitions,
		origins = origins,
		texts = texts,
		tiers = function(category)
			if cached_tiers[category] == nil then
				cached_tiers[category] = mod_tiers.on_category(mod_files, category, texts) or false
			end
			return cached_tiers[category] or nil
		end,
	}
	local items_tab = build.itemsTab
	local found = {}
	if slot_name then
		local slot, slot_err = items.find_slot(items_tab, slot_name, "slot")
		if not slot then
			return nil, slot_err
		end
		local item = items_tab.items[slot.selItemId]
		if not item then
			return invalid("'slot' '" .. slot_name .. "' has no item")
		end
		local entry = item_entry(item, slot.slotName, context)
		entry.text = item:BuildRaw()
		found[1] = entry
		return { items = found }
	end
	for _, slot in ipairs(items_tab.orderedSlots) do
		local item = items_tab.items[slot.selItemId]
		if item and slot.shown() then
			found[#found + 1] = item_entry(item, slot.slotName, context)
		end
	end
	return { items = found, gemGroups = gem_groups(build) }
end

-- What the loaded build has: the `items` and `gemGroups`, or with a slot only that item with its
-- `text`. `mod_files` holds PoB's data files named in show.files. Returns nil and the error when
-- the slot is unknown or empty.
function show.run(build, slot_name, mod_files)
	local ok, result, err = pcall(run, build, slot_name, mod_files)
	if not ok then
		return nil, { code = "show_failed", message = "could not read the build: " .. tostring(result) }
	end
	return result, err
end

return show
