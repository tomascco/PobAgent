-- The allocated notables and keystones of the build, with the text that counts in it. PoB has
-- that text only in the tooltip of its tree, which also tries each passive in the calculator and
-- adds up a jewel's line once for each stat of it, so the text is put together here.
-- luacheck: globals new modLib
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")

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

-- The text with the numbers of its mods scaled, as PoB scales the mods themselves. A number that
-- the text has in another form, such as per minute, stays as it is.
local function scaled_text(text, mods, scale)
	local done = {}
	for _, mod in ipairs(mods) do
		local scaled = new("ModList"):ModList()
		scaled:ScaleAddMod(mod, scale)
		local before, after = number_of(mod), number_of(scaled[1])
		if before and after and before ~= after and not done[before] then
			done[before] = true
			local replaced = false
			text = text:gsub("%d+%.?%d*", function(digits)
				if not replaced and tonumber(digits) == before then
					replaced = true
					return tostring(after)
				end
			end)
		end
	end
	return text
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

-- Whether the mod that a jewel gives to the passive counts whenever the passive does. In a passive
-- of one weapon set, PoB gives all the mods the condition of that set.
local function counts_with(node, mod, weapon_set)
	if weapon_set_of(node) then
		return true
	end
	for _, tag in ipairs(mod) do
		local set = tag.type == "Condition" and type(tag.var) == "string" and tag.var:match("^WeaponSet(%d)")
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

-- The text of the passive as it counts in the build: its lines and those that the jewels around
-- it add, with the numbers that a jewel raises.
local function stats_of(node, weapon_set)
	local added, seen, effect = {}, {}, 0
	for _, mod in ipairs(node.finalModList or {}) do
		if mod.parsedLine and counts_with(node, mod, weapon_set) then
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
			local set = slot.weaponSet
			if item and set and set ~= env.weaponSet and set <= items_tab:GetWeaponSetCount() then
				for _, mod in ipairs(item.modList or item.slotModList[slot.slotNum]) do
					-- One with a tag has a condition, which only the calculation knows whether it is met.
					if mod.name == name and not mod[1] then
						add(name, mod.value, mod.source, set)
					end
				end
			end
		end
	end
	return tablex.insertvalues(always, in_set)
end

-- The notables and keystones that count in the build, by name, each with `name`, `type`, `stats`
-- and, when it has one, the `ascendancy`, the `source` and the `weaponSet`.
function passives.of(build)
	local env = build.calcsTab.mainEnv
	local found, by_name, in_tree = {}, {}, {}
	local function add(node, source, set)
		local entry = {
			name = node.dn,
			type = type_of(node),
			stats = stats_of(node, env.weaponSet),
			ascendancy = node.ascendancyName,
			source = source,
			weaponSet = set,
		}
		found[#found + 1] = entry
		by_name[node.dn] = by_name[node.dn] or entry
	end
	for id, node in pairs(env.allocNodes) do
		if type_of(node) and build.spec.allocNodes[id] then
			add(node, nil, weapon_set_of(node))
			in_tree[node.dn] = true
		end
	end
	for _, grant in ipairs(grants_of(build, env)) do
		local node, entry = grant.node, by_name[grant.node.dn]
		if entry and (in_tree[node.dn] or not entry.weaponSet or entry.weaponSet == grant.set) then
			entry.source = entry.source or grant.source
		elseif type_of(node) then
			add(node, grant.source, grant.set)
		end
	end
	table.sort(found, function(left, right)
		if left.name ~= right.name then
			return left.name < right.name
		end
		return (left.weaponSet or 0) < (right.weaponSet or 0)
	end)
	return found
end

return passives
