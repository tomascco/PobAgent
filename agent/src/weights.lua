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
-- the mods on the site, by id. None for a stat that the site does not have, or that has no words.
local function site_mods(kind, hash, lines, texts)
	local id = mod_sources.trade_id(kind, hash)
	if table.concat(lines) == "" then
		return {}
	elseif texts[id] then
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

-- The mods that can roll on the base, as the trade site tells them: by trade id, with the `kind`
-- and the `texts` to try. These are of the best tier at its best roll. There is more than one when
-- the tiers do not have the same words, as "an additional Arrow" and "2 additional Arrows", or
-- the best ones do not have the same tags.
local function candidates_of(base, mod_files, texts)
	local candidates = {}
	mod_sources.each_on_base(mod_files, base, function(kind, mod)
		for hash, lines in pairs(mod.tradeHashes) do
			for _, site_mod in ipairs(site_mods(kind, hash, lines, texts)) do
				local rolled = tablex.imap(best_roll, site_mod.lines)
				local pattern, sum = tier_key(table.concat(rolled, "\n"))
				local candidate = candidates[site_mod.id] or { kind = kind, tiers = {} }
				candidates[site_mod.id] = candidate
				local best = candidate.tiers[pattern]
				if not best or sum > best.sum then
					best = { sum = sum, texts = {} }
					candidate.tiers[pattern] = best
				end
				if sum == best.sum then
					best.texts[text_of(kind, mod, rolled)] = true
				end
			end
		end
	end)
	return tablex.map(function(candidate)
		local found = {}
		for _, tier in pairs(candidate.tiers) do
			tablex.insertvalues(found, tablex.keys(tier.texts))
		end
		table.sort(found)
		return { kind = candidate.kind, texts = found }
	end, candidates)
end

-- The gain of adding each mod that can roll on the base of the item, best first, without those
-- that add nothing; and the texts of those that PoB does not understand.
local function gains_of(item, gain_of, mod_files)
	local texts = mod_sources.site_texts(LoadModule("Classes/TradeHelpers").getTradeStats())
	local entries, unread = {}, {}
	for id, candidate in pairs(candidates_of(item.base, mod_files, texts)) do
		local best, is_read
		for _, text in ipairs(candidate.texts) do
			local changed = items.with_mod(item, text)
			local gain = changed and gain_of(changed) or 0
			if gain > (best and best.gainPercent or 0) then
				best = { text = text, tradeId = id, kind = candidate.kind, gainPercent = gain }
			end
			is_read = is_read or changed ~= nil
		end
		entries[#entries + 1] = best
		if not is_read then
			unread[#unread + 1] = candidate.texts[1]:gsub("{[^}]*}", ""):gsub("\n", " ")
		end
	end
	table.sort(entries, function(a, b)
		local order = calculation.gain_order(a.gainPercent, b.gainPercent)
		if order ~= nil then
			return order
		end
		return a.tradeId < b.tradeId
	end)
	table.sort(unread)
	return entries, unread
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
	local judge = calculation.new_judge(build, stat_weights)
	local function gain_of(changed)
		return judge.score({ repSlotName = slot_name, repItem = changed }).gain
	end
	local gains, unread = gains_of(item, gain_of, mod_files)
	local warnings = { items.unread_warning(item, slot_name) }
	if #unread > 0 then
		table.insert(warnings, "PoB does not understand these mods that " .. item.baseName
			.. " can have, so they are not in 'gains': " .. table.concat(unread, " | "))
	end
	return {
		slot = slot_name,
		gains = tablex.sub(gains, 1, request.limit),
		equipped = losses_of(item, gain_of),
		warnings = #warnings > 0 and warnings or nil,
	}
end

-- Measures the mods on the item in the slot for the request, from weights_request.load(). Returns
-- the slot, the `gains` of those that can roll on its base, the losses of its own (`equipped`) and
-- the `warnings`, if there is any. Or returns nil and the error. `mod_files` holds PoB's data
-- files named in weights.files.
function weights.run(build, slot_name, request, mod_files)
	local ok, result, err = pcall(run, build, slot_name, request, mod_files)
	if not ok then
		return nil, { code = "weights_failed", message = "could not measure the mods: " .. tostring(result) }
	end
	return result, err
end

return weights
