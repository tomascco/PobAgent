-- The allocated notables and keystones of the build, with the text that counts in it. PoB has
-- that text only in the tooltip of its tree, which also tries each passive in the calculator and
-- adds up a jewel's line once for each stat of it, so the text is put together here.
-- luacheck: globals new modLib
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

-- The number of a mod, without its sign, wherever PoB keeps it, or nil when it has none.
local function number_of(mod)
	local value = mod.value
	while type(value) == "table" do
		value = value.mod and value.mod.value or value[value.keyOfScaledMod or "value"]
	end
	return type(value) == "number" and math.abs(value) or nil
end

-- Whether the number between the two positions of the text is that of the mod at the index. The same
-- number may be there for something else, as in "1% increased Damage per 1% Chance to Block", so PoB
-- reads the text with another one in its place, to see whether the mod changes.
local function is_number_of(mods, index, text, first, last)
	local number = number_of(mods[index])
	local other = modLib.parseMod(text:sub(1, first - 1) .. number + 1 .. text:sub(last + 1)) or {}
	return not other[index] or number_of(other[index]) ~= number
end

-- The text with the numbers of its mods scaled, as PoB scales the mods themselves. A number that
-- the text has in another form, such as per minute, stays as it is.
local function scaled_text(text, mods, scale)
	local scaled = new("ModList"):ModList()
	scaled:ScaleAddList(mods, scale)
	-- PoB reads in one line what the tree breaks in two.
	local line = text:gsub("\n", " ")
	return (text:gsub("()(%d+%.?%d*)()", function(first, digits, next_position)
		for index, mod in ipairs(mods) do
			if number_of(mod) == tonumber(digits) and number_of(scaled[index]) ~= number_of(mod)
				and is_number_of(mods, index, line, first, next_position - 1) then
				return tostring(number_of(scaled[index]))
			end
		end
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
			text = scaled_text(text, parsed.list, scale)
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
local function counts_with(build, mod, weapon_set)
	local socket = build.spec.nodes[tonumber(mod.source:match("^Tree:(%d+)"))]
	local set = socket and weapon_set_of(socket)
	return not set or set == weapon_set
end

-- How much of itself the passive gives, with the increase in percent that jewels give it. PoB
-- scales only some notables.
local function scale_of(node, effect)
	local is_scaled = node.type == "Notable" and not (node.ascendancyName or node.isQuestReward or node.isAttribute)
	return is_scaled and effect > 0 and 1 + effect / 100 or 1
end

-- The text of the passive as it counts with the weapon set: its lines and those that the jewels
-- around it add, with the numbers that a jewel raises.
local function stats_of(build, node, weapon_set)
	local added, seen, effect = {}, {}, 0
	for _, mod in ipairs(node.finalModList or {}) do
		if mod.parsedLine and counts_with(build, mod, weapon_set) then
			-- Each stat of a jewel's line is one mod, all with the same line and source.
			local key = tostring(mod.source) .. "\n" .. mod.parsedLine
			if mod.name == "JewelNotablePassiveSkillEffect" then
				effect = effect + mod.value
			elseif mod.name ~= "JewelSmallPassiveSkillEffect" and not seen[key] then
				seen[key] = true
				added[#added + 1] = mod.parsedLine
			end
		end
	end
	local scale = scale_of(node, effect)
	local lines = own_lines(node, scale)
	for _, line in ipairs(added) do
		local mods = scale ~= 1 and modLib.parseMod(line)
		lines[#lines + 1] = mods and scaled_text(line, mods, scale) or line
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

-- The weapon set that has the item of a mod's source in one of its slots, or nil.
local function set_of_source(items_tab, source, weapon_set)
	local id = tonumber(source:match("^Item:(%d+):"))
	for _, slot in ipairs(items_tab.orderedSlots) do
		if id and slot.weaponSet == weapon_set and slot.selItemId == id then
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
