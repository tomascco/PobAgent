-- Tells what each mod is worth on the item in a slot: those that can roll on its base, by what
-- they would add to the build, and its own, by what the build would lose without them. Its own are
-- the implicit and explicit ones, not its enchantments and runes. The build itself stays as it is:
-- each mod is judged as a change to the item in memory, as `simulate` does.
-- luacheck: globals itemLib LoadModule
local tablex = require("pl.tablex")
local calculation = require("calculation")
local checks = require("checks")
local items = require("items")
local mod_sources = require("mod_sources")
local trade_query = require("trade_query")

local weights = {}

-- The PoB data files that run() needs, for loader.data().
weights.files = mod_sources.files

-- The line with the best roll of each range: the end farther from zero, as in "-(25-15)%". Only
-- a harmful mod is better with less, and it is never a gain.
local function best_roll(line)
	-- PoB applies one roll to the whole line, so each range is left with only its best end.
	local narrowed = line:gsub("%((%-?[%d.]+)%-(%-?[%d.]+)%)", function(first, last)
		local best = math.abs(first) > math.abs(last) and first or last
		return "(" .. best .. "-" .. best .. ")"
	end)
	return itemLib.applyRange(narrowed, 1)
end

-- What tells which tier is better: the text with # in place of the numbers, and the sum of these.
-- Of the tiers with the same words, the best one has the largest sum.
local function tier_key(text)
	local sum = 0
	local pattern = text:gsub("%d+%.?%d*", function(number)
		sum = sum + tonumber(number)
		return "#"
	end)
	return pattern, sum
end

-- The lines of a stat of a mod, each with the `id` it has on the trade site. The site has a stat
-- shown as a name, such as "Legacy of Amethyst", as one mod for each name. `texts` are those of
-- the mods on the site, by id. None for a stat that the site does not have.
local function site_mods(kind, hash, lines, texts)
	local id = mod_sources.trade_id(kind, hash)
	if texts[id] then
		return { { id = id, lines = lines } }
	end
	local options = itemLib.getLookupOptions(lines[1]) or { { line = lines[1] } }
	local found = {}
	for _, option in ipairs(options) do
		local number = 1
		while texts[id .. "|" .. number] do
			if texts[id .. "|" .. number] == option.line then
				found[#found + 1] = { id = id .. "|" .. number, lines = { option.line } }
			end
			number = number + 1
		end
	end
	return found
end

-- The text that adds the lines of the mod to an item, marked as PoB writes them. Those of a
-- corruption are enchantments, whose tags PoB does not count.
local function text_of(kind, mod, lines)
	local mark = ""
	if kind == "corrupted" then
		mark = "{enchant}"
	elseif #mod.modTags > 0 then
		mark = "{tags:" .. table.concat(mod.modTags, ",") .. "}"
	end
	return table.concat(tablex.imap(function(line)
		return mark .. line
	end, lines), "\n")
end

-- The text without the tags that text_of() puts in it.
local function without_tags(text)
	return (text:gsub("{tags:[^}]*}", ""))
end

-- What tells which of two mods with the same text, but for its tags, is easier to get: normal before
-- the other origins, then the lowest level. An unknown level goes after a known one. The rest only
-- keeps the choice the same in every run.
local function is_easier(a, b)
	local a_normal, b_normal = a.origin == "normal", b.origin == "normal"
	if a_normal ~= b_normal then
		return a_normal
	end
	local a_level, b_level = a.level or math.huge, b.level or math.huge
	if a_level ~= b_level then
		return a_level < b_level
	end
	if a.origin ~= b.origin then
		return a.origin < b.origin
	end
	return (a.affix or "") < (b.affix or "")
end

-- The mods that can roll on the base, as the trade site tells them: by trade id, with the `kind`
-- and the `entries` to try, each a `text` with the `affix`, `origin` and `level` of its tier. These
-- are of the best tier at its best roll. There is more than one when the tiers do not have the same
-- words, as "an additional Arrow" and "2 additional Arrows", or the best ones do not have the
-- same tags.
local function candidates_of(base, mod_files, texts)
	local candidates = {}
	mod_sources.each_on_base(mod_files, base, function(kind, mod, origin)
		for hash, lines in pairs(mod.tradeHashes) do
			for _, site_mod in ipairs(site_mods(kind, hash, lines, texts)) do
				local rolled = tablex.imap(best_roll, site_mod.lines)
				local pattern, sum = tier_key(table.concat(rolled, "\n"))
				local candidate = candidates[site_mod.id] or { kind = kind, tiers = {} }
				candidates[site_mod.id] = candidate
				local best = candidate.tiers[pattern]
				if not best or sum > best.sum then
					best = { sum = sum, entries = {} }
					candidate.tiers[pattern] = best
				end
				if sum == best.sum then
					local text = text_of(kind, mod, rolled)
					local entry = {
						text = text,
						affix = mod_sources.affix_of(mod),
						origin = origin,
						level = mod.level,
					}
					local old = best.entries[text]
					if not old or is_easier(entry, old) then
						best.entries[text] = entry
					end
				end
			end
		end
	end)
	return tablex.map(function(candidate)
		local found = {}
		for _, tier in pairs(candidate.tiers) do
			for _, entry in pairs(tier.entries) do
				found[#found + 1] = entry
			end
		end
		table.sort(found, function(a, b)
			return a.text < b.text
		end)
		return { kind = candidate.kind, entries = found }
	end, candidates)
end

-- Whether the entry is a better choice than the best one so far: it gains more or, when only the tags
-- tell them apart and these change nothing, it is easier to get.
local function is_better(entry, gain, best)
	if not best then
		return gain > 0
	end
	return gain > best.gainPercent
		or gain == best.gainPercent and without_tags(entry.text) == without_tags(best.text) and is_easier(entry, best)
end

-- The gain of adding each mod that can roll on the base of the item, best first, without those
-- that add nothing. A mod that PoB does not understand adds nothing.
local function gains_of(item, gain_of, mod_files)
	local texts = mod_sources.site_texts(LoadModule("Classes/TradeHelpers").getTradeStats())
	local candidates = candidates_of(item.base, mod_files, texts)
	local entries = {}
	for id, candidate in pairs(candidates) do
		local best
		for _, entry in ipairs(candidate.entries) do
			local changed = items.with_mod(item, entry.text)
			local gain = changed and gain_of(changed) or 0
			if is_better(entry, gain, best) then
				entry.tradeId = id
				entry.kind = candidate.kind
				entry.gainPercent = gain
				best = entry
			end
		end
		entries[#entries + 1] = best
	end
	table.sort(entries, function(a, b)
		local order = calculation.gain_order(a.gainPercent, b.gainPercent)
		if order ~= nil then
			return order
		end
		return a.tradeId < b.tradeId
	end)
	return entries
end

-- The loss of taking out each mod of the item, largest first.
local function losses_of(item, gain_of)
	local entries = tablex.imap(function(mod)
		-- Not -gain, which would print the loss of nothing as -0.
		return { text = mod.line, lossPercent = 0 - gain_of(mod.item) }
	end, items.without_each_mod(item))
	table.sort(entries, function(a, b)
		local order = calculation.gain_order(a.lossPercent, b.lossPercent)
		if order ~= nil then
			return order
		end
		return a.text < b.text
	end)
	return entries
end

local function run(build, slot_name, request, mod_files)
	local stat_weights, weights_err = trade_query.resolve_weights(request.statWeights)
	if not stat_weights then
		return nil, weights_err
	end
	local slot, slot_err = items.find_slot(build.itemsTab, slot_name, "slot")
	if not slot then
		return nil, slot_err
	end
	local item = build.itemsTab.items[slot.selItemId]
	if not item then
		return checks.invalid("'slot' '" .. slot_name
			.. "' has no item, so there is no base to measure the mods on")
	end
	local judge = calculation.new_judge(build, stat_weights, nil, request.includeRunicWard)
	local function gain_of(changed)
		return judge.score({ repSlotName = slot_name, repItem = changed }).gain
	end
	return {
		slot = slot_name,
		gains = tablex.sub(gains_of(item, gain_of, mod_files), 1, request.limit),
		equipped = losses_of(item, gain_of),
	}
end

-- Measures the mods on the item in the slot for the request, from weights_request.load(). Returns
-- the slot, the `gains` of those that can roll on its base and the losses of its own (`equipped`).
-- Or returns nil and the error. Runic Ward is worth nothing, as in `trade`, unless the request
-- includes it. `mod_files` holds PoB's data files named in weights.files.
function weights.run(build, slot_name, request, mod_files)
	local ok, result, err = pcall(run, build, slot_name, request, mod_files)
	if not ok then
		return nil, { code = "weights_failed", message = "could not measure the mods: " .. tostring(result) }
	end
	return result, err
end

return weights
