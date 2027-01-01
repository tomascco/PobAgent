-- The allocated notables and keystones of the build, with the text that counts in it. PoB has
-- that text only in the tooltip of its tree, which also tries each passive in the calculator and
-- adds up a jewel's line once for each stat of it, so the text is put together here.
-- luacheck: globals new modLib
local stringx = require("pl.stringx")

local passives = {}

-- How the output calls PoB's types of passives. The others are left out.
local types = { Notable = "notable", Keystone = "keystone" }

-- PoB has the option chosen in a notable, such as the culture of Traditions of Combat, as a small
-- passive, but it is what the notable gives.
local function type_of(node)
	return types[node.type] or node.isMultipleChoiceOption and types.Notable or nil
end

-- The number of a mod, wherever PoB keeps it, or nil when it has none.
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
local function counts(mod, node, weapon_set)
	if node.allocMode ~= 0 then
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

-- The text of the passive as it counts in the build: its lines and those that the jewels around
-- it add, with the numbers that a jewel raises.
local function stats_of(node, weapon_set)
	local added, seen, effect = {}, {}, 0
	for _, mod in ipairs(node.finalModList or {}) do
		if mod.parsedLine and counts(mod, node, weapon_set) then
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
	local scale = 1
	-- The passives that PoB scales.
	if effect > 0 and node.type == "Notable" and not (node.ascendancyName or node.isQuestReward or node.isAttribute) then
		scale = 1 + effect / 100
	end
	local lines = own_lines(node, scale)
	for _, line in ipairs(added) do
		local mods = scale ~= 1 and modLib.parseMod(line)
		lines[#lines + 1] = mods and scaled_text(line, mods, scale) or line
	end
	return lines
end

-- What grants each passive that the tree does not need to have, by the passive's id.
local function sources_of(build, env)
	local sources = {}
	for _, row in ipairs(env.modDB:Tabulate("LIST", nil, "GrantedPassive")) do
		local source = row.mod.source
		-- PoB repeats the mods of an amulet to add its effect, without saying which item it is.
		if type(source) == "string" and not stringx.startswith(source, "Many Sources") then
			for _, node in ipairs(build.spec:ResolveGrantedPassiveNodes(row.value)) do
				sources[node.id] = sources[node.id] or source
			end
		end
	end
	return sources
end

-- The notables and keystones that count in the build, by name, each with `name`, `type`, `stats`
-- and, when it has one, the `ascendancy`, the `source` and the `weaponSet`.
function passives.of(build)
	local env = build.calcsTab.mainEnv
	local sources = sources_of(build, env)
	local nodes = {}
	for _, node in pairs(env.allocNodes) do
		if type_of(node) then
			nodes[#nodes + 1] = node
		end
	end
	table.sort(nodes, function(left, right)
		if left.dn ~= right.dn then
			return left.dn < right.dn
		end
		return left.id < right.id
	end)
	local found = {}
	for index, node in ipairs(nodes) do
		found[index] = {
			name = node.dn,
			type = type_of(node),
			stats = stats_of(node, env.weaponSet),
			ascendancy = node.ascendancyName,
			source = sources[node.id],
			weaponSet = node.allocMode ~= 0 and node.allocMode or nil,
		}
	end
	return found
end

return passives
