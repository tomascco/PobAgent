-- Prints what the loaded build has: its equipped items with their mods and its gem groups.
-- It only reads the build; nothing is changed or saved.
-- luacheck: globals itemLib
local tablex = require("pl.tablex")
local utils = require("pl.utils")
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

-- The mod lines that have all the lines of the affix, or nil when some are missing. `by_line` has the
-- mod lines to look among, by their line. PoB may have joined the lines of a mod in one.
local function lines_given(affix, by_line)
	local joined = by_line[table.concat(affix.lines, "\n")]
	if joined then
		return { joined }
	end
	local given = {}
	for index, line in ipairs(affix.lines) do
		given[index] = by_line[line]
		if not given[index] then
			return nil
		end
	end
	return given
end

-- The affix that gives the first of the mod lines, the one with the most lines among them, those that
-- it gives, and whether any affix fits. The affix is nil when none fits, or when others with as many
-- lines do as well.
local function affix_of_first(affixes, side, mod_lines)
	local by_line = {}
	for index = #mod_lines, 1, -1 do
		by_line[mod_lines[index].line] = mod_lines[index]
	end
	local best, given, is_certain = nil, { mod_lines[1] }, false
	for _, affix in ipairs(affixes) do
		local lines = affix.side == side and lines_given(affix, by_line)
		if lines and tablex.find(lines, mod_lines[1]) then
			if not best or #affix.lines > #best.lines then
				best, given, is_certain = affix, lines, true
			elseif #affix.lines == #best.lines
				and (affix.origin ~= best.origin or not tablex.deepcompare(affix.lines, best.lines)) then
				is_certain = false
			end
		end
	end
	return is_certain and best or nil, given, best ~= nil
end

-- Finds the affixes of the mod lines that no entry of the item has, as PoB leaves the desecrated and
-- the bloodmarked ones, and adds them to the assignments. Returns how many affixes the lines are, or
-- nil when it is not known: two lines that fit no affix may be of the same one.
local function assign_unlisted(affixes, side, mod_lines, assignments)
	local count, unknown = 0, 0
	while #mod_lines > 0 do
		local affix, given, fits = affix_of_first(affixes, side, mod_lines)
		unknown = unknown + (fits and 0 or 1)
		for _, mod_line in ipairs(given) do
			assignments[mod_line] = affix
		end
		count = count + 1
		mod_lines = tablex.filter(mod_lines, function(mod_line)
			return not tablex.find(given, mod_line)
		end)
	end
	return unknown < 2 and count or nil
end

-- The affixes of the base, as mod_sources.affixes_on_base() gives them. One whose value PoB shows as a
-- name, such as "Legacy of (1-14)", is there once for each name, as PoB writes it on the item.
local function affixes_of(data, base)
	local affixes = {}
	for _, affix in ipairs(mod_sources.affixes_on_base(data, base)) do
		affixes[#affixes + 1] = affix
		for _, option in ipairs(#affix.lines == 1 and itemLib.getLookupOptions(affix.lines[1]) or {}) do
			affixes[#affixes + 1] = tablex.merge(affix, { lines = { option.line } }, true)
		end
	end
	return affixes
end

-- Which affix, with its `def` and `origin`, each explicit mod line of the item belongs to, and how
-- many prefixes and suffixes it uses, nil for a side when it is not known. It matches the lines with
-- the affix entries of the item, and the others with the affixes of its base. A line whose affix is
-- not certain is left out of the assignments.
local function analyze_explicit(item, context)
	local definitions = context.definitions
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

	local assignments, covered, uncovered = {}, {}, { prefix = {}, suffix = {} }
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
						assignments[mod.mod_line] = {
							def = best[1].def,
							origin = mod_sources.origin_on_base(context.data, best[1].id, item.base),
						}
					end
				else
					table.insert(uncovered[side], mod.mod_line)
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
		if #uncovered[side] > 0 then
			local count = assign_unlisted(context.affixes(item.base), side, uncovered[side], assignments)
			used[side] = count and used[side] + math.max(0, count - unmatched_headers)
		end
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
-- one of its explicit mods, or how many affixes its mods are, is not known.
local function free_affixes(item, used)
	if item.rarity ~= "MAGIC" and item.rarity ~= "RARE" or not (used.prefix and used.suffix) then
		return nil
	end
	for _, mod in ipairs(items.mods_of(item)) do
		if mod.list == item.explicitModLines and not mod.mod_line.prefix and not mod.mod_line.suffix then
			return nil
		end
	end
	local total, base_limit = item.affixLimit, 0
	-- PoB works out the limits only of an item with affix entries. In the others, the limit of each
	-- side is only what the item adds to the usual one.
	if not total or total == 0 then
		if item.rarity == "MAGIC" then
			total = 2
		elseif item.type == "Jewel" and not (item.base and item.base.subType == "Abyss" and item.corrupted) then
			total = 4
		else
			total = 6
		end
		base_limit = total / 2
	end
	local function count(list, side)
		local limit = list.limit and math.max(0, math.min(base_limit + list.limit, total)) or total / 2
		return math.max(0, limit - used[side])
	end
	return count(item.prefixes or {}, "prefix"), count(item.suffixes or {}, "suffix")
end

local function item_entry(item, slot_name, context)
	local assignments, used = analyze_explicit(item, context)
	local mods = {}
	local function add_mod(mod, kind)
		local entry = { text = mod.line, kind = kind }
		local mod_line = mod.mod_line
		local affix = mod_line.prefix and "prefix" or mod_line.suffix and "suffix"
		if affix then
			entry.affix = affix
			local assignment = kind == "explicit" and assignments[mod_line]
			if assignment then
				local origin = assignment.origin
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

-- The other skills that the gem grants. PoB also has there the supports by which a gem works on
-- others, such as that of Blasphemy, which are no skills.
local function grants_of(gem)
	local grants = {}
	local data = gem.gemData
	if not data then
		return grants
	end
	for _, effect in ipairs(data.additionalGrantedEffects or {}) do
		local name = type(effect) == "table" and not effect.support and text_of(effect.name)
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

-- Whether the slot is of a weapon set that the build has but that is not the active one.
local function is_in_other_set(items_tab, slot)
	return slot.weaponSet ~= nil and slot.weaponSet ~= items_tab.activeItemSet.weaponSet
		and slot.weaponSet <= items_tab:GetWeaponSetCount() and not slot.inactive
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
		affixes = utils.memoize(function(base)
			return affixes_of(mod_files, base)
		end),
	}
	local items_tab = build.itemsTab
	local function is_selectable(slot)
		return slot.shown() or is_in_other_set(items_tab, slot)
	end
	local function entry_of(slot, item)
		local entry = item_entry(item, slot.slotName, context)
		entry.inactive = is_in_other_set(items_tab, slot) or nil
		return entry
	end
	local found = {}
	if slot_name then
		local slot, slot_err = items.find_slot(items_tab, slot_name, "slot", is_selectable)
		if not slot then
			return nil, slot_err
		end
		local item = items_tab.items[slot.selItemId]
		if not item then
			return invalid("'slot' '" .. slot_name .. "' has no item")
		end
		local entry = entry_of(slot, item)
		entry.text = item:BuildRaw()
		found[1] = entry
		return { items = found }
	end
	for _, slot in ipairs(items_tab.orderedSlots) do
		local item = items_tab.items[slot.selItemId]
		if item and is_selectable(slot) then
			found[#found + 1] = entry_of(slot, item)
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
