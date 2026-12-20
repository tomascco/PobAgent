-- Turns a loaded PoB build into plain data. The set of stats comes from PoB's
-- own code for saving a build, not from a list kept here.
local stats = {}

-- Save writes each value with tostring, which keeps 14 significant digits.
-- The values are read again from PoB's output instead, at full precision;
-- the saved text is the fallback for a stat this module cannot trace back.
local function saved_value(raw)
	if raw == nil then
		return nil
	end
	return tonumber(raw) or raw
end

-- Save names a player stat after its display entry: stat plus childStat.
local function player_sources(build)
	local sources = {}
	for _, stat_data in ipairs(build.displayStats or {}) do
		if stat_data.stat then
			local name = stat_data.stat .. (stat_data.childStat or "")
			sources[name] = sources[name] or stat_data
		end
	end
	for _, stat in ipairs(build.extraSaveStats or {}) do
		sources[stat] = sources[stat] or { stat = stat }
	end
	return sources
end

local function player_value(output, source)
	if not source then
		return nil
	end
	local value = output[source.stat]
	if source.childStat then
		value = type(value) == "table" and value[source.childStat] or nil
	end
	if type(value) == "number" then
		return value
	end
	return nil
end

function stats.from_build(build, name)
	local node = { elem = "Build" }
	build:Save(node)

	local data = {
		build = {
			name = name,
			class = node.attrib and node.attrib.className,
			ascendancy = node.attrib and node.attrib.ascendClassName,
			level = node.attrib and tonumber(node.attrib.level),
		},
		stats = {},
	}

	local calcs_tab = build.calcsTab
	local main_skill = calcs_tab and calcs_tab.mainEnv and calcs_tab.mainEnv.player and calcs_tab.mainEnv.player.mainSkill
	if main_skill then
		local ok, display_name = pcall(function()
			return calcs_tab.calcs.getActiveSkillDisplayName(main_skill)
		end)
		if ok and display_name then
			data.build.mainSkill = display_name
		end
	end

	local output = calcs_tab and calcs_tab.mainOutput or {}
	local minion_output = type(output.Minion) == "table" and output.Minion or {}
	local skill_dps = type(output.SkillDPS) == "table" and output.SkillDPS or {}
	local sources = player_sources(build)

	local minion_stats = {}
	local full_dps_skills = {}
	for _, child in ipairs(node) do
		if type(child) == "table" then
			local attrib = child.attrib or {}
			if child.elem == "PlayerStat" then
				local value = player_value(output, sources[attrib.stat])
				data.stats[attrib.stat] = value or saved_value(attrib.value)
			elseif child.elem == "MinionStat" then
				local value = minion_output[attrib.stat]
				if type(value) ~= "number" then
					value = saved_value(attrib.value)
				end
				minion_stats[attrib.stat] = value
			elseif child.elem == "FullDPSSkill" then
				-- Save writes one entry per SkillDPS item, in order.
				local skill = skill_dps[#full_dps_skills + 1]
				local dps = skill and type(skill.dps) == "number" and skill.dps * (skill.count or 1)
				full_dps_skills[#full_dps_skills + 1] = {
					name = attrib.stat,
					dps = dps or saved_value(attrib.value),
					skillPart = attrib.skillPart,
					source = attrib.source,
				}
			end
		end
	end

	if next(minion_stats) then
		data.minionStats = minion_stats
	end
	if #full_dps_skills > 0 then
		data.fullDpsSkills = full_dps_skills
	end
	return data
end

-- The stats the GUI saved in the build file, read from the Build element that
-- build input already found. `count` is every saved entry, of all three kinds;
-- it only tells an unsaved build apart from a saved one.
function stats.saved(build_element)
	local saved = { player = {}, minion = {}, fullDps = {}, count = 0 }
	for _, child in ipairs(build_element) do
		if type(child) == "table" then
			local attrib = child.attrib or {}
			if child.elem == "PlayerStat" or child.elem == "MinionStat" then
				if not attrib.stat or not attrib.value then
					return nil, {
						code = "invalid_saved_stats",
						message = "the build file has a " .. child.elem
							.. " without a 'stat' or 'value' attribute",
					}
				end
				local target = child.elem == "PlayerStat" and saved.player or saved.minion
				target[attrib.stat] = attrib.value
				saved.count = saved.count + 1
			elseif child.elem == "FullDPSSkill" then
				if not attrib.stat or not attrib.value then
					return nil, {
						code = "invalid_saved_stats",
						message = "the build file has a FullDPSSkill without a 'stat' or 'value' attribute",
					}
				end
				saved.fullDps[#saved.fullDps + 1] = attrib
				saved.count = saved.count + 1
			end
		end
	end
	return saved
end

-- A number matches when the relative difference is at most 1e-6. Infinity
-- matches only infinity of the same sign; nan matches nan.
local function matches(gui, ours)
	local left, right = tonumber(gui), tonumber(ours)
	if left == nil or right == nil then
		return gui == ours
	end
	if left ~= left and right ~= right then
		return true
	end
	if left == right then
		return true
	end
	if left == math.huge or left == -math.huge or right == math.huge or right == -math.huge then
		return false
	end
	return math.abs(left - right) <= 1e-6 * math.max(math.abs(left), math.abs(right))
end

local function compare_map(mismatches, kind, gui_stats, our_stats)
	local names = {}
	for name in pairs(gui_stats) do
		names[name] = true
	end
	for name in pairs(our_stats) do
		names[name] = true
	end
	local ordered = {}
	for name in pairs(names) do
		ordered[#ordered + 1] = name
	end
	table.sort(ordered)
	for _, name in ipairs(ordered) do
		local gui, ours = gui_stats[name], our_stats[name]
		if gui == nil or ours == nil or not matches(gui, ours) then
			mismatches[#mismatches + 1] = {
				kind = kind,
				stat = name,
				gui = saved_value(gui),
				ours = ours,
			}
		end
	end
	return #ordered
end

-- Save names each FullDPSSkill after the skill, so the entries are matched by
-- that name; entries with the same name are paired in order. A skill present
-- on only one side is a mismatch.
local function compare_full_dps(mismatches, gui_entries, our_entries)
	local gui_by_name, our_by_name, names = {}, {}, {}
	for _, entry in ipairs(gui_entries) do
		local list = gui_by_name[entry.stat] or {}
		gui_by_name[entry.stat] = list
		list[#list + 1] = entry
		names[entry.stat] = true
	end
	for _, entry in ipairs(our_entries) do
		if entry.name then
			local list = our_by_name[entry.name] or {}
			our_by_name[entry.name] = list
			list[#list + 1] = entry
			names[entry.name] = true
		end
	end
	local ordered = {}
	for name in pairs(names) do
		ordered[#ordered + 1] = name
	end
	table.sort(ordered)
	for _, name in ipairs(ordered) do
		local gui_list, our_list = gui_by_name[name] or {}, our_by_name[name] or {}
		for index = 1, math.max(#gui_list, #our_list) do
			local gui_entry, our_entry = gui_list[index], our_list[index]
			local gui = gui_entry and saved_value(gui_entry.value)
			local ours = our_entry and our_entry.dps
			if not gui_entry or not our_entry or not matches(gui, ours) then
				mismatches[#mismatches + 1] = {
					kind = "fullDps",
					stat = name,
					gui = gui,
					ours = ours,
				}
			end
		end
	end
	return #ordered
end

-- Compares what we computed with what the GUI saved. A stat present on only
-- one side is a mismatch, with the missing value left out. `compared` counts
-- the distinct stats compared, not the tags the file happens to hold.
function stats.check(data, saved)
	local mismatches = {}
	local compared = compare_map(mismatches, "player", saved.player, data.stats or {})
	compared = compared + compare_map(mismatches, "minion", saved.minion, data.minionStats or {})
	compared = compared + compare_full_dps(mismatches, saved.fullDps, data.fullDpsSkills or {})
	return { compared = compared, mismatches = mismatches }
end

return stats
