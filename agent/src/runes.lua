-- Gives an item the runes that a request names, and chooses those that a listing is judged with:
-- those it has for sale, those of the equipped item, the common ones that suit it best or those
-- that the request names. PoB's CopyAnointsAndAugments does not fit: it only copies, and it
-- empties the sockets left over.
-- luacheck: globals data new
local tablex = require("pl.tablex")
local adjustment = require("adjustment")
local mod_sources = require("mod_sources")

local runes = {}

-- The runes that the owner has plenty of. Any other may cost more than the item.
local common = tablex.imap(function(name)
	return "Greater " .. name .. " Rune"
end, { "Body", "Desert", "Glacial", "Storm", "Iron", "Mind", "Resolve", "Robust", "Adept" })

-- What PoB has for a socket with nothing in it.
local none = "None"

-- What the line of an item that takes the runes of another type says.
local other_type = "gains bonuses from Socketed "

-- With up to a pair of sockets, every combination of the common runes is tried.
local pair = 2

-- Two gains closer than this are the same one but for rounding.
local tolerance = 1e-9

local function is_rune(name)
	return name ~= none
end

local function names_of(sockets)
	return tablex.filter(sockets, is_rune)
end

-- The names of the runes that PoB lets the item have, as a set.
local function fitting_names(valid_runes)
	local names = {}
	for _, rune in ipairs(valid_runes) do
		names[rune.name] = is_rune(rune.name) or nil
	end
	return names
end

-- One item of each kind that takes runes in the category: PoB tells them by the type of the base.
-- Some bases and unique items take the runes of another type, which one of their lines says.
local function samples_of(category)
	local samples = {}
	local function add(base, line)
		local item = new("Item"):Item("Rarity: RARE\nSample\n" .. base.name .. "\nSockets: S\nImplicits: 0\n" .. line)
		if item.base then
			samples[#samples + 1] = item
		end
	end
	local function add_other_types(base, text)
		for line in text:gmatch("[^\n]*" .. other_type .. "[^\n]*") do
			add(base, (line:gsub("{[^}]*}", "")))
		end
	end
	local seen = {}
	for _, base in pairs(data.itemBases) do
		if mod_sources.is_in_category(base, category) then
			if (base.socketLimit or 0) > 0 and not seen[base.type] then
				seen[base.type] = true
				add(base, "")
			end
			add_other_types(base, base.implicit or "")
		end
	end
	for _, texts in pairs(data.uniques) do
		for _, text in ipairs(texts) do
			local unique = text:find(other_type, 1, true) and new("Item"):Item(text, "UNIQUE")
			if unique and unique.base and mod_sources.is_in_category(unique.base, category) then
				add_other_types(unique.base, text)
			end
		end
	end
	return samples
end

-- What is wrong with a list of names in a field of the request, if anything. `fitting` has the
-- names that fit, as a set, and `target` says where they would go.
local function unfit(names, fitting, field, target)
	for position, name in ipairs(names) do
		if not fitting[name] then
			local place = "'" .. name .. "' in '" .. field .. "[" .. position - 1 .. "]'"
			local known = tablex.keys(fitting)
			table.sort(known)
			return (data.itemMods.Runes[name] and "the rune " .. place .. " does not fit '" .. target .. "'"
				or "unknown rune " .. place) .. "; runes for '" .. target .. "': "
				.. (#known > 0 and table.concat(known, ", ") or "none")
		end
	end
end

-- What is wrong with a list of names for a slot, if anything. `category` is that of the items
-- searched for the slot, as mod_sources names it.
function runes.check(items_tab, names, slot, category)
	local known_names = {}
	for _, sample in ipairs(samples_of(category)) do
		tablex.update(known_names, fitting_names(items_tab:GetValidRunesForItem(sample)))
	end
	return unfit(names, known_names, "runes", slot)
end

-- What each socket of the item has, with `none` for the empty ones.
local function sockets_of(item)
	local sockets = {}
	for index = 1, item.itemSocketCount do
		sockets[index] = item.runes[index] or none
	end
	return sockets
end

-- The names of the runes of the item, without its empty sockets.
function runes.of(item)
	return names_of(sockets_of(item))
end

-- Gives the item exactly those runes, with more sockets when it has too few and its base takes
-- them. Those bound to their socket stay, whether the list has them or not. Returns the names of
-- the bound ones that the list does not have, or nil and the message of what is wrong; `field` is
-- where the request has the names. The item has to be read again to count them.
function runes.set(items_tab, item, names, field)
	local limit = math.max(item.itemSocketCount, item.base.socketLimit or 0)
	if limit == 0 then
		return nil, "'" .. field .. "' does not go with " .. item.name .. ", which takes no runes"
	end
	local valid_runes = items_tab:GetValidRunesForItem(item)
	local message = unfit(names, fitting_names(valid_runes), field, item.name)
	if message then
		return nil, message
	end
	local sockets, free, left, kept = sockets_of(item), {}, tablex.copy(names), {}
	for index, name in ipairs(sockets) do
		if not items_tab:IsSocketBoundRune(item, name, valid_runes) then
			free[#free + 1] = index
		elseif tablex.find(left, name) then
			table.remove(left, tablex.find(left, name))
		else
			kept[#kept + 1] = name
		end
	end
	local room = limit - #sockets + #free
	if #left > room then
		return nil, "'" .. field .. "' has more runes than " .. item.name .. " takes: it has room for " .. room
	end
	for index = #sockets + 1, #sockets + #left - #free do
		free[#free + 1] = index
	end
	for position, index in ipairs(free) do
		sockets[index] = left[position] or none
	end
	item.runes, item.itemSocketCount = sockets, #sockets
	item:UpdateRunes()
	return kept
end

-- How many sockets the item can have: as many as the equipped one, up to the limit of its base,
-- and never fewer than its own.
local function socket_count(item, equipped)
	local wanted = equipped and equipped.itemSocketCount or 0
	return math.max(item.itemSocketCount, math.min(wanted, item.base.socketLimit or 0))
end

-- What a judgement is worth against another: one that is closer to keeping the constraint wins,
-- and then the one with the larger gain. A gain that is not a number loses to any that is.
local function is_better(a, b)
	if a.shortfall ~= b.shortfall then
		return a.shortfall < b.shortfall
	elseif a.gain ~= a.gain then
		return false
	end
	return b.gain ~= b.gain or a.gain > b.gain + tolerance
end

-- The best of the ways, the first one of those that are as good.
local function best_of(ways)
	return tablex.reduce(function(best, way)
		return is_better(way.judgement, best.judgement) and way or best
	end, ways)
end

-- What tries ways to fill the sockets of the item. It has `listed`, the way that the item is for
-- sale; `free`, how many sockets can take another rune; `fits`, the set of the runes that do;
-- `try`, which returns the way with other runes; and `wear`, which leaves the item in one.
local function new_fitting(items_tab, item, equipped, judge)
	local valid_runes = items_tab:GetValidRunesForItem(item)
	local own = sockets_of(item)
	local bound = tablex.imap(function(name)
		return items_tab:IsSocketBoundRune(item, name, valid_runes)
	end, own)
	local count = socket_count(item, equipped)
	-- PoB does not always know which rune a line is from, so the lines are kept too.
	local own_runes, own_count, own_lines = item.runes, item.itemSocketCount, tablex.copy(item.runeModLines)

	local fitting = {
		listed = { sockets = own, judgement = judge() },
		fits = fitting_names(valid_runes),
		free = count - #tablex.filter(bound, function(is_bound)
			return is_bound
		end),
	}

	-- The sockets with the names in those that are free, in order. The others keep what they have,
	-- and a socket is added only for a rune.
	local function fill(names)
		local sockets, position = {}, 0
		for index = 1, count do
			if not bound[index] then
				position = position + 1
			end
			sockets[index] = not bound[index] and names[position] or own[index] or none
		end
		while #sockets > #own and not is_rune(sockets[#sockets]) do
			table.remove(sockets)
		end
		return sockets
	end

	function fitting.wear(way)
		if way == fitting.listed then
			item.runes, item.itemSocketCount = own_runes, own_count
			item.runeModLines = tablex.copy(own_lines)
		else
			item.runes, item.itemSocketCount = tablex.copy(way.sockets), #way.sockets
			item:UpdateRunes()
		end
		item:BuildModList()
	end

	function fitting.try(names)
		local way = { sockets = fill(names) }
		if #way.sockets == #own and tablex.compare_no_order(way.sockets, own) then
			return fitting.listed
		end
		fitting.wear(way)
		way.judgement = judge()
		return way
	end

	return fitting
end

-- The way with the common runes that suit the item best, or nil when none fits or no socket is free.
local function try_common(fitting)
	local names = tablex.filter(common, function(name)
		return fitting.fits[name]
	end)
	if #names == 0 or fitting.free == 0 then
		return nil
	elseif fitting.free > pair then
		-- One socket at a time, with the next ones still empty.
		local chosen, best = tablex.new(fitting.free, none), nil
		for position = 1, fitting.free do
			best = best_of(tablex.imap(function(name)
				local tried = tablex.copy(chosen)
				tried[position] = name
				local way = fitting.try(tried)
				return { name = name, way = way, judgement = way.judgement }
			end, names))
			chosen[position] = best.name
		end
		return best.way
	end
	local ways = {}
	for first, name in ipairs(names) do
		for second = first, fitting.free == pair and #names or first do
			ways[#ways + 1] = fitting.try({ name, names[second] })
		end
	end
	return best_of(ways)
end

-- The way that counts, for the `runes` of the request.
local function choose(fitting, equipped, wanted)
	local listed = fitting.listed
	local function try_fitting(names)
		return fitting.try(tablex.filter(names, function(name)
			return fitting.fits[name]
		end))
	end
	if wanted == "best" then
		local ways = { listed }
		if equipped then
			ways[#ways + 1] = try_fitting(equipped.runes)
		end
		ways[#ways + 1] = try_common(fitting)
		return best_of(ways)
	end
	-- Runes never drop a listing that keeps the constraint without them.
	local named = try_fitting(wanted)
	return named.judgement.shortfall > 0 and listed.judgement.shortfall == 0 and listed or named
end

-- Puts in the item the runes that it is judged with, given the one in its slot, if any, and what
-- the request wants: "best", "listed" or a list of names. `judge` judges the item as
-- it is at that moment and returns the `gain` and the `shortfall`, which is 0 when it keeps
-- the constraint. Returns what changed (`runes` and `sockets`), or nil when nothing did, the
-- judgement of the item and that of the item with the sockets it has for sale.
function runes.apply(items_tab, item, equipped, wanted, judge)
	if wanted == "listed" or not adjustment.can_change(item) then
		local judgement = judge()
		return nil, judgement, judgement
	end
	local fitting = new_fitting(items_tab, item, equipped, judge)
	local listed = fitting.listed
	local way = choose(fitting, equipped, wanted)
	fitting.wear(way)
	if way == listed then
		return nil, listed.judgement, listed.judgement
	end
	local before, after = names_of(listed.sockets), names_of(way.sockets)
	local changed = {}
	if not tablex.compare_no_order(before, after) then
		changed.runes = { before = before, after = after }
	end
	if #way.sockets ~= #listed.sockets then
		changed.sockets = { before = #listed.sockets, after = #way.sockets }
	end
	return changed, way.judgement, listed.judgement
end

return runes
