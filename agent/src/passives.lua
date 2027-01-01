-- The allocated notables and keystones of the build, with the text that counts in it. PoB has
-- that text only in the tooltip of its tree, which also tries each passive in the calculator and
-- adds up a jewel's line once for each stat of it, so the text is put together here.
-- luacheck: globals new modLib round
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")
local items = require("items")

local passives = {}

-- How the output calls PoB's types of passives. The others are left out.
local types = { Notable = "notable", Keystone = "keystone" }

-- PoB has the option chosen in a notable, such as the culture of Traditions of Combat, as a small
-- passive, but it is what the notable gives.
local function type_of(node)
	return types[node.type] or node.isMultipleChoiceOption and types.Notable or nil
end

-- The weapon set that the passive is allocated in, or nil when it is in all of them.
local function weapon_set_of(node)
	return node.allocMode ~= 0 and node.allocMode or nil
end

-- The number of a mod, wherever PoB keeps it, or nil when it has none.
local function number_of(mod)
	local value = mod and mod.value
	while type(value) == "table" do
		value = value.mod and value.mod.value or value[value.keyOfScaledMod or "value"]
	end
	return type(value) == "number" and value or nil
end

-- The mods as PoB scales them.
local function scaled_mods(mods, scale)
	local scaled = new("ModList"):ModList()
	scaled:ScaleAddList(mods, scale)
	return scaled
end

-- How much the number of a mod changes when that of the text goes up by one, or nil when it does not
-- change. `other` is the mod with the higher number. When PoB cannot read the text with that one, the
-- mod follows the number of the text only if it is the same.
local function slope_of(mod, other, text_number)
	local number = number_of(mod)
	if not other then
		return math.abs(number) == text_number and number / text_number or nil
	end
	local slope = (number_of(other) or number) - number
	return slope ~= 0 and slope or nil
end

-- A number of a text, after its position.
local number_pattern = "()(%d*%.?%d+)"

-- The text, whose mods PoB reads as `mods`, with the numbers that give the `counted` ones. PoB may
-- keep a number in another form, as "Defend with 120% of Armour" is 20, and a text may have others
-- that are not of the mod, as in "1% increased Damage per 1% Chance to Block". So PoB reads the text
-- with each number one higher, which tells what a change of it does to each mod.
local function text_with(text, mods, counted)
	local changed = {}
	for index, mod in ipairs(mods) do
		local number, target = number_of(mod), number_of(counted[index])
		if number and target and number ~= target then
			changed[#changed + 1] = index
		end
	end
	if #changed == 0 then
		return text
	end
	-- PoB reads in one line what the tree breaks in two.
	local line = text:gsub("\n", " ")
	local numbers, common = {}, nil
	for first, digits, next_position in line:gmatch(number_pattern .. "()") do
		local number = tonumber(digits)
		local other, extra = modLib.parseMod(line:sub(1, first - 1) .. number + 1 .. line:sub(next_position))
		local followed = 0
		for _, index in ipairs(changed) do
			local slope = slope_of(mods[index], other and not extra and other[index], number)
			if slope then
				followed = followed + 1
				numbers[first] = numbers[first]
					or round(number + (number_of(counted[index]) - number_of(mods[index])) / slope, 2)
			end
		end
		-- One number that all the mods follow is the one that changes: in "10% chance to Defend with
		-- 200% of Armour", the armour and not the chance, which is only in the average.
		if followed == #changed then
			common = common or first
		end
	end
	return (text:gsub(number_pattern, function(first)
		return (not common or first == common) and numbers[first] and tostring(numbers[first]) or nil
	end))
end

-- The passive's own lines. PoB parses together the lines of one stat that the tree breaks in two.
local function own_lines(node, scale)
	local lines = {}
	local index = 1
	while node.sd[index] do
		local parsed = node.mods[index] or {}
		-- The choices of a passive that are not made yet, which add nothing.
		if parsed.isVariantName then
			break
		end
		local last = index
		while node.mods[last + 1] and node.mods[last + 1].combined do
			last = last + 1
		end
		local text = table.concat(node.sd, "\n", index, last)
		if scale ~= 1 and parsed.list and not parsed.extra then
			text = text_with(text, parsed.list, scaled_mods(parsed.list, scale))
		end
		for _, line in ipairs(stringx.splitlines(text)) do
			if line:match("%S") then
				lines[#lines + 1] = line
			end
		end
		index = last + 1
	end
	return lines
end

-- Whether the mod that a jewel gives to a passive counts with the weapon set: not when the socket of
-- the jewel is allocated in another one. The mod itself does not tell it, since in a passive of one
-- set PoB gives all the mods the condition of that set.
local function jewel_counts_in(build, mod, weapon_set)
	local socket = build.spec.nodes[tonumber(mod.source:match("^Tree:(%d+)"))]
	local set = socket and weapon_set_of(socket)
	return not set or set == weapon_set
end

-- Whether the weapon set is one that PoB counts the mod with, by the condition that it gives the mod.
local function condition_holds_in(mod, weapon_set)
	for _, tag in ipairs(mod) do
		local set = tag.type == "Condition" and tostring(tag.var):match("^WeaponSet(%d)")
		if set and tonumber(set) ~= weapon_set then
			return false
		end
	end
	return true
end

-- How much of itself the passive gives, with the increase in percent that jewels give it. PoB
-- scales only some notables.
local function scale_of(node, effect)
	local is_scaled = node.type == "Notable" and not (node.ascendancyName or node.isQuestReward or node.isAttribute)
	return is_scaled and effect > 0 and 1 + effect / 100 or 1
end

-- The line of a jewel whose first mod is at the index: its `text`, the `mods` that PoB reads in it and
-- the `counted` ones of the passive. Each stat of the line is one mod, one after the other. The
-- Adorned raises them, and PoB then puts the number of each in the place of the first of the line.
local function jewel_line(list, index)
	local text = list[index].parsedLine
	local mods = modLib.parseMod(text) or {}
	return { text = text, mods = mods, counted = tablex.sub(list, index, index + math.max(#mods, 1) - 1) }
end

-- The text of the passive as it counts with the weapon set: its lines and those that the jewels
-- around it add, with the numbers that a jewel raises.
local function stats_of(build, node, weapon_set)
	local active_set = build.calcsTab.mainEnv.weaponSet
	-- PoB has raised the mods of the jewels too, except in a passive of another weapon set.
	local added, effect, pending_effect = {}, 0, 0
	local list = node.finalModList or {}
	local index = 1
	while list[index] do
		local mod = list[index]
		local counts = mod.parsedLine and jewel_counts_in(build, mod, weapon_set)
		local step = 1
		if mod.name == "JewelNotablePassiveSkillEffect" then
			if counts then
				effect = effect + mod.value
				pending_effect = pending_effect + (condition_holds_in(mod, active_set) and 0 or mod.value)
			end
		elseif mod.parsedLine and mod.name ~= "JewelSmallPassiveSkillEffect" then
			local line = jewel_line(list, index)
			step = #line.counted
			if counts then
				added[#added + 1] = line
			end
		end
		index = index + step
	end
	local lines = own_lines(node, scale_of(node, effect))
	local pending_scale = scale_of(node, pending_effect)
	for _, line in ipairs(added) do
		lines[#lines + 1] = text_with(line.text, line.mods, scaled_mods(line.counted, pending_scale))
	end
	return lines
end

-- The passives that the mod of an item gives: "Allocates <name>", or the name of a keystone alone.
local function granted_by(build, name, value)
	if name == "GrantedPassive" then
		return build.spec:ResolveGrantedPassiveNodes(value)
	end
	return { build.spec.tree.keystoneMap[value] }
end

-- The weapon set that has the item of a mod's source in one of its slots, or nil. A jewel socket that
-- the weapon does not have may keep the id of a jewel that counts in another place.
local function set_of_source(items_tab, source, weapon_set)
	local id = tonumber(source:match("^Item:(%d+):"))
	for _, slot in ipairs(items_tab.orderedSlots) do
		if id and slot.weaponSet == weapon_set and slot.selItemId == id and not slot.inactive then
			return weapon_set
		end
	end
end

-- What items and custom modifiers grant, each with the `node`, its `source` and the `set`, when it
-- counts only with the weapons of that set. Those that always count come first.
local function grants_of(build, env)
	local always, in_set = {}, {}
	local function add(name, value, source, set)
		for _, node in ipairs(granted_by(build, name, value)) do
			local list = set and in_set or always
			list[#list + 1] = { node = node, source = source, set = set }
		end
	end
	local items_tab = build.itemsTab
	for _, name in ipairs({ "GrantedPassive", "Keystone" }) do
		for _, row in ipairs(env.modDB:Tabulate("LIST", nil, name)) do
			local source = row.mod.source
			-- PoB gives the keystones of the tree in the same way, and repeats the mods of an amulet to
			-- add its effect, without saying which item it is.
			if type(source) == "string" and not source:find("^Tree") and not source:find("^Many Sources") then
				add(name, row.value, source, set_of_source(items_tab, source, env.weaponSet))
			end
		end
		-- PoB calculates with the weapons of one set, so those of the others are read from the items.
		for _, slot in ipairs(items_tab.orderedSlots) do
			local item = items_tab.items[slot.selItemId]
			if item and items.is_in_other_set(items_tab, slot, env.weaponSet) then
				for _, mod in ipairs(item.modList or item.slotModList[slot.slotNum]) do
					-- One with a tag has a condition, which only the calculation knows whether it is met.
					if mod.name == name and not mod[1] then
						add(name, mod.value, mod.source, slot.weaponSet)
					end
				end
			end
		end
	end
	return tablex.insertvalues(always, in_set)
end

-- The passives of the tree and the grants, each once for each weapon set that it counts in, or once
-- when it always counts: with its `node`, the `source` when an item grants it, and the `set`. What a
-- weapon grants adds nothing to one that always counts, so it is not its source.
local function passives_by_set(build, env)
	local by_passive = {}
	local function add(node, source, set)
		-- Two passives may have the same name, and a jewel may put another in the place of one.
		local key = node.id .. " " .. node.dn
		local sets = by_passive[key] or {}
		local same = sets[set or "always"]
		if same then
			same.source = same.source or source
		elseif not set then
			-- It counts also in the sets that it was in.
			by_passive[key] = { always = { node = node, source = source } }
		elseif not sets.always then
			sets[set] = { node = node, source = source, set = set }
			by_passive[key] = sets
		end
	end
	for id, node in pairs(env.allocNodes) do
		if type_of(node) and build.spec.allocNodes[id] then
			add(node, nil, weapon_set_of(node))
		end
	end
	for _, grant in ipairs(grants_of(build, env)) do
		if type_of(grant.node) then
			add(grant.node, grant.source, grant.set)
		end
	end
	return tablex.reduce(tablex.insertvalues, tablex.imap(tablex.values, tablex.values(by_passive)), {})
end

-- The notables and keystones that count in the build, by name, each with `name`, `type`, `stats`
-- and, when it has one, the `ascendancy`, the `source` and the `weaponSet`.
function passives.of(build)
	local env = build.calcsTab.mainEnv
	local found = tablex.imap(function(passive)
		local node = passive.node
		return {
			name = node.dn,
			type = type_of(node),
			stats = stats_of(build, node, passive.set or env.weaponSet),
			ascendancy = node.ascendancyName,
			source = passive.source,
			weaponSet = passive.set,
		}
	end, passives_by_set(build, env))
	table.sort(found, function(left, right)
		if left.name ~= right.name then
			return left.name < right.name
		end
		return (left.weaponSet or 0) < (right.weaponSet or 0)
	end)
	return found
end

return passives
