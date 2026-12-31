-- Tells the tiers that a mod of the trade site has on the items of a category, from PoB's files:
-- the text of each one, whether it is a prefix or a suffix, how it gets on the item, the item level
-- it needs and which bases have it, when not all of them do.
local tablex = require("pl.tablex")
local mod_sources = require("mod_sources")

local mod_tiers = {}

local affix_of_type = { Prefix = "prefix", Suffix = "suffix" }

-- What tells which tier of a stat is better: the sum of the numbers in its lines, whatever their
-- sign, as a penalty is better when it is larger too.
local function size_of(lines)
	local sum = 0
	for number in table.concat(lines, " "):gmatch("%d+%.?%d*") do
		sum = sum + tonumber(number)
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

local function is_better(a, b)
	if a.size ~= b.size then
		return a.size > b.size
	elseif a.level ~= b.level then
		return a.level > b.level
	elseif a.origin ~= b.origin and (a.origin == "normal" or b.origin == "normal") then
		return a.origin == "normal"
	end
	return a.key < b.key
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
		local key = table.concat({ text, mod.type or "", origin, mod.level, essence or "" }, "\0")
		by_key[site_mod.key] = by_key[site_mod.key] or {}
		-- PoB has some tiers more than once, each for other bases.
		local tier = by_key[site_mod.key][key]
		if not tier then
			tier = {
				key = key,
				size = size_of(lines),
				text = text,
				affix = affix_of_type[mod.type],
				origin = origin,
				essence = essence,
				level = mod.level,
				having = {},
			}
			by_key[site_mod.key][key] = tier
		end
		tablex.update(tier.having, tablex.makeset(having))
	end

	mod_sources.each_on_bases(data, bases, function(kind, mod, origin, having)
		for hash, lines in pairs(mod.tradeHashes) do
			for _, site_mod in ipairs(mod_sources.site_mods(kind, hash, lines, texts)) do
				add(site_mod, mod, lines, origin, having)
			end
		end
	end)

	mod_sources.each_essence_mod(data, function(mod, essence, base_type)
		local having = tablex.filter(bases, function(base)
			return base.type == base_type
		end)
		if #having > 0 then
			for hash, lines in pairs(mod.tradeHashes) do
				for _, site_mod in ipairs(mod_sources.site_mods_of_essence(hash, lines, texts)) do
					add(site_mod, mod, lines, "essence", having, essence)
				end
			end
		end
	end)

	return tablex.map(function(tiers)
		tiers = tablex.values(tiers)
		table.sort(tiers, is_better)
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
