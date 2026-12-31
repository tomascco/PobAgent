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

local invalid = checks.invalid

local function text_of(value)
	return type(value) == "string" and value:match("%S") and value or nil
end

-- The line on the item that a definition gives, with the range of its affix entry.
local function rendered_line(line, ranges, range)
	if ranges or range then
		local ok, rendered = pcall(itemLib.applyRange, line, ranges or range)
		if ok then
			return rendered
		end
	end
	return nil
end

local function side_of(mod_line)
	if mod_line.prefix then
		return "prefix"
	elseif mod_line.suffix then
		return "suffix"
	end
end

-- Which definition each explicit mod line of the item belongs to, and how many prefixes and
-- suffixes it uses, by matching its lines with the affix entries of the item. A line whose entry
-- is not certain is left out of the assignments.
local function analyze_explicit(item, definitions)
	local entries = { prefix = item.prefixes or {}, suffix = item.suffixes or {} }
	local candidates = {}
	for _, side in ipairs({ "prefix", "suffix" }) do
		for _, entry in ipairs(entries[side]) do
			local id = entry.modId
			if id and id ~= "None" then
				local def = item.affixes and item.affixes[id] or definitions[id]
				local lines = mod_sources.definition_lines(def)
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
							side = side, id = id, def = def, entry = entry, raw = raw, rendered = rendered,
						}
					end
				end
			end
		end
	end

	local assignments, covered, uncovered = {}, {}, { prefix = 0, suffix = 0 }
	for _, mod in ipairs(items.mods_of(item)) do
		if mod.list == item.explicitModLines then
			local side = side_of(mod.mod_line)
			if side then
				local line = mod.mod_line.line
				local best_score, best = 0, nil
				for _, candidate in ipairs(candidates) do
					if candidate.side == side then
						local score = 0
						if line == candidate.raw then
							score = 2
						elseif candidate.rendered and line == candidate.rendered then
							score = 1
						end
						if score > 0 then
							if score > best_score then
								best_score, best = score, { candidate }
							elseif score == best_score then
								best[#best + 1] = candidate
							end
						end
					end
				end
				if best then
					for _, candidate in ipairs(best) do
						covered[candidate.entry] = true
					end
					local only = true
					for _, candidate in ipairs(best) do
						if candidate.id ~= best[1].id then
							only = false
							break
						end
					end
					if only then
						assignments[mod.mod_line] = best[1]
					end
				else
					uncovered[side] = uncovered[side] + 1
				end
			end
		end
	end

	local used = { prefix = 0, suffix = 0 }
	for _, side in ipairs({ "prefix", "suffix" }) do
		local unmatched_headers = 0
		for _, entry in ipairs(entries[side]) do
			if entry.modId and entry.modId ~= "None" then
				used[side] = used[side] + 1
				if not covered[entry] then
					unmatched_headers = unmatched_headers + 1
				end
			end
		end
		used[side] = used[side] + math.max(0, uncovered[side] - unmatched_headers)
	end
	return assignments, used
end

local function mod_kind(item, mod)
	local mod_line = mod.mod_line
	if mod.list == item.enchantModLines then
		return mod_line.line:match("^Allocates ") and "anoint" or "corrupted"
	elseif mod.list == item.implicitModLines then
		return "implicit"
	end
	return "explicit"
end

-- The limits of the free prefixes and suffixes of a magic or rare item, or nil when the affix of
-- one of its explicit mods is not known.
local function free_affixes(item, used)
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
	local function count(list, side)
		local limit = list.limit or total / 2
		return math.max(0, limit - used[side])
	end
	return count(item.prefixes or {}, "prefix"), count(item.suffixes or {}, "suffix")
end

local function item_entry(item, slot_name, context)
	local assignments, used = analyze_explicit(item, context.definitions)
	local mods = {}
	local function add_mod(mod, kind)
		local entry = { text = mod.line, kind = kind }
		local mod_line = mod.mod_line
		local affix = mod_line.prefix and "prefix" or mod_line.suffix and "suffix"
		if affix then
			entry.affix = affix
			local assignment = kind == "explicit" and assignments[mod_line]
			if assignment then
				local origin = mod_sources.origin_on_base(context.data, assignment.id, item.base)
				if origin then
					entry.origin = origin
					local category = mod_sources.category_of(item.base)
					local tiers = category and context.tiers(category)
					local tier = tiers
						and mod_tiers.of_definition(tiers, assignment.def, item.base, affix, origin, context.texts)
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
	local free_prefixes, free_suffixes = free_affixes(item, used)
	if free_prefixes then
		entry.freePrefixes = free_prefixes
		entry.freeSuffixes = free_suffixes
	end
	return entry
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
			local description = text_of(effect.description)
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
	}
	if effect then
		entry.support = effect.support == true
		local description = text_of(effect.description)
		if description then
			entry.description = description
		end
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
	local definitions = mod_sources.definitions(mod_files)
	local texts = mod_sources.site_texts(mod_files.TradeSiteStats)
	local cached_tiers = {}
	local context = {
		data = mod_files,
		definitions = definitions,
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
