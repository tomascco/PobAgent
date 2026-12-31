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

-- What makes two affixes tiers of the same mod: the stats that they change, as the trade site knows
-- them, their side and how they get on the item. Their words may differ: "an additional Arrow" is a
-- tier of "2 additional Arrows".
local function family_of(affix)
	local hashes = tablex.imap(tostring, tablex.keys(affix.def.tradeHashes or {}))
	table.sort(hashes)
	return table.concat({ affix.side, affix.origin, unpack(hashes) }, "\0")
end

-- The place of an affix among the tiers of its mod on a base, 1 for the best, and how many they are.
-- `affixes` are those of the base, as mod_sources.affixes_on_base() gives them. Nil when the affix is
-- not one of them.
function mod_tiers.of_affix(affixes, affix)
	local family, tiers = family_of(affix), {}
	local function key_of(def)
		return table.concat(mod_sources.definition_lines(def), "\n") .. "\0" .. (def.level or "")
	end
	for _, other in ipairs(affixes) do
		if family_of(other) == family then
			local key = key_of(other.def)
			tiers[key] = { key = key, size = size_of(mod_sources.definition_lines(other.def)),
				level = other.def.level, origin = other.origin }
		end
	end
	tiers = tablex.values(tiers)
	sort_tiers(tiers)
	local wanted = key_of(affix.def)
	local place = tablex.find_if(tiers, function(tier)
		return tier.key == wanted
	end)
	return place, place and #tiers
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
