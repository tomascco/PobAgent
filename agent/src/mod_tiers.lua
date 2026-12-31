-- Tells the tiers that a mod of the trade site has on the items of a category, from PoB's files:
-- the text of each one, whether it is a prefix or a suffix, how it gets on the item, the item level
-- it needs and which bases have it, when not all of them do.
local tablex = require("pl.tablex")
local utils = require("pl.utils")
local mod_sources = require("mod_sources")

local mod_tiers = {}

-- What a tier adds to its stat: the sum of the numbers in its lines, with the average of each range.
-- It is below zero when the tier takes from the stat, as in "15% reduced Attack Speed" and "-(8-3)".
local function size_of(lines)
	local sum = 0
	for _, line in ipairs(lines) do
		local sign = (line:find("%f[%a]reduced%f[%A]") or line:find("%f[%a]less%f[%A]")) and -1 or 1
		local averaged = line:gsub("%((%-?[%d.]+)%-(%-?[%d.]+)%)", function(first, last)
			return (first + last) / 2
		end)
		for number in averaged:gmatch("%-?%d+%.?%d*") do
			sum = sum + sign * number
		end
	end
	return sum
end

-- What PoB calls the kind of a base. The types that have only one, such as the weapons, are told by
-- themselves where there are others.
local function kind_of(base, has_types)
	return base.subType or has_types and base.type or nil
end

-- What names the bases that have a tier, a set, among those of the category: their kinds, or
-- the names of the bases of a kind that has others without the tier. Nil when all of them have it.
-- Nobody makes an item on a prize, which has few mods: those are told only when no other base
-- has the tier.
local function names_of(having, bases, prizes)
	local has_types = tablex.find_if(bases, function(base)
		return base.type ~= bases[1].type
	end) ~= nil
	local is_split, is_partial = {}, false
	for _, base in ipairs(bases) do
		if not having[base] and not prizes[base] then
			is_partial = true
			is_split[kind_of(base, has_types) or ""] = true
		end
	end
	if not is_partial then
		return nil
	end
	local names, prize_names = {}, {}
	for base in pairs(having) do
		local kind = kind_of(base, has_types)
		if prizes[base] then
			prize_names[base.name] = true
		else
			names[kind and not is_split[kind] and kind or base.name] = true
		end
	end
	names = next(names) and names or prize_names
	names = tablex.keys(names)
	table.sort(names)
	return names
end

-- Whether the tier goes before the other one of the same mod. One without a level goes after.
local function is_better(a, b)
	local level_a, level_b = a.level or 0, b.level or 0
	if a.size ~= b.size then
		return a.size > b.size
	elseif level_a ~= level_b then
		return level_a > level_b
	elseif a.origin ~= b.origin and (a.origin == "normal" or b.origin == "normal") then
		return a.origin == "normal"
	end
	return a.key < b.key
end

-- Sorts the tiers of a mod, best first. When none of them adds to the stat, the mod is good for
-- taking from it, as in "reduced Flask Charges used", and the one that takes the most is the best.
local function sort_tiers(tiers)
	local adds = tablex.find_if(tiers, function(tier)
		return tier.size > 0
	end)
	if not adds then
		for _, tier in ipairs(tiers) do
			tier.size = -tier.size
		end
	end
	table.sort(tiers, is_better)
end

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

local function base_matches(bases, base)
	if not bases then
		return true
	end
	for _, name in ipairs(bases) do
		if name == base.name or name == base.type or name == base.subType then
			return true
		end
	end
	return false
end

-- The tier of the mod that the definition is, on the base, in order, and where its own tier is.
-- `tiers` is what on_category() gives for the category of the base. Nil when the data does not
-- tell it for certain.
function mod_tiers.of_definition(tiers, def, base, side, origin, texts)
	if not tiers then
		return nil
	end
	local lines = mod_sources.definition_lines(def)
	if not lines then
		return nil
	end
	local wanted_words = words_of(lines)
	local keys = trade_keys_of(def, texts)
	local sorted = tablex.keys(keys)
	table.sort(sorted)
	local found_tiers, seen = {}, {}
	for _, key in ipairs(sorted) do
		for _, tier in ipairs(tiers[key] or {}) do
			if tier.affix == side and tier.origin == origin and base_matches(tier.bases, base)
				and words_of_text(tier.text) == wanted_words then
				local id = table.concat({ tier.text, tier.origin, tostring(tier.essence), tostring(tier.level) }, "\0")
				if not seen[id] then
					seen[id] = true
					found_tiers[#found_tiers + 1] = tier
				end
			end
		end
	end
	local full = table.concat(lines, "\n")
	local found, count = nil, 0
	for index, tier in ipairs(found_tiers) do
		if tier.text == full then
			found, count = index, count + 1
		end
	end
	if count ~= 1 then
		return nil
	end
	return { tier = found, tiers = #found_tiers, range = found_tiers[found].text }
end

-- The tiers of each mod on the items of the category, best first, by the `key` that
-- mod_sources.site_mods() gives to the mod. `data` holds the files, by name, and `texts` are those
-- of mod_sources.site_texts().
function mod_tiers.on_category(data, category, texts)
	local bases, prizes = mod_sources.bases_of(data, category)
	local by_key = {}

	local function add(site_mod, mod, lines, origin, having, essence)
		local text = table.concat(tablex.imap(function(line)
			return site_mod.is_named and line == lines[1] and site_mod.text or line
		end, mod_sources.lines_of(mod)), "\n")
		local tier_key = table.concat({ text, mod.type or "", origin, mod.level or "", essence or "" }, "\0")
		local tiers = by_key[site_mod.key] or {}
		by_key[site_mod.key] = tiers
		-- PoB has some tiers more than once, each for other bases.
		local tier = tiers[tier_key]
		if not tier then
			tier = {
				key = tier_key,
				size = size_of(lines),
				text = text,
				affix = mod_sources.affix_of(mod),
				origin = origin,
				essence = essence,
				level = mod.level,
				having = {},
			}
			tiers[tier_key] = tier
		end
		tablex.update(tier.having, tablex.makeset(having))
	end

	-- Adds the tier to each mod that site_mods_of(hash, lines, texts) finds for its stats.
	local function add_stats(site_mods_of, mod, origin, having, essence)
		for hash, lines in pairs(mod.tradeHashes) do
			for _, site_mod in ipairs(site_mods_of(hash, lines, texts)) do
				add(site_mod, mod, lines, origin, having, essence)
			end
		end
	end

	mod_sources.each_on_bases(data, bases, function(kind, mod, origin, having)
		add_stats(utils.bind1(mod_sources.site_mods, kind), mod, origin, having)
	end)

	mod_sources.each_essence_mod(data, function(mod, essence, base_type)
		local having = tablex.filter(bases, function(base)
			return base.type == base_type
		end)
		if #having > 0 then
			add_stats(mod_sources.site_mods_of_essence, mod, "essence", having, essence)
		end
	end)

	return tablex.map(function(tiers)
		tiers = tablex.values(tiers)
		sort_tiers(tiers)
		return tablex.imap(function(tier)
			return {
				text = tier.text,
				affix = tier.affix,
				origin = tier.origin,
				essence = tier.essence,
				level = tier.level,
				bases = names_of(tier.having, bases, prizes),
			}
		end, tiers)
	end, by_key)
end

return mod_tiers
