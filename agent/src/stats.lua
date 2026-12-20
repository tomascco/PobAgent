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

-- The stats the GUI saved in the build file, read from the document the build
-- input already validated. `count` is every saved entry, of all three kinds.
function stats.saved(document)
	local saved = { player = {}, minion = {}, fullDps = {}, count = 0 }
	local build_element
	for _, child in ipairs(document[1]) do
		if type(child) == "table" and child.elem == "Build" then
			build_element = child
			break
		end
	end
	for _, child in ipairs(build_element or {}) do
		if type(child) == "table" then
			local attrib = child.attrib or {}
			if child.elem == "PlayerStat" then
				saved.player[attrib.stat] = attrib.value
				saved.count = saved.count + 1
			elseif child.elem == "MinionStat" then
				saved.minion[attrib.stat] = attrib.value
				saved.count = saved.count + 1
			elseif child.elem == "FullDPSSkill" then
				saved.fullDps[#saved.fullDps + 1] = attrib
				saved.count = saved.count + 1
			end
		end
	end
	return saved
end

local function numeric(value)
	if type(value) == "number" then
		return value
	end
	if type(value) == "string" then
		return tonumber(value)
	end
	return nil
end

-- A number matches when the relative difference is at most 1e-6. Infinity
-- matches only infinity of the same sign; nan matches nan.
local function matches(gui, ours)
	local left, right = numeric(gui), numeric(ours)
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
end

-- Save writes one FullDPSSkill per SkillDPS item, in order, so the entries
-- correspond by position.
local function compare_full_dps(mismatches, gui_entries, our_entries)
	for index = 1, math.max(#gui_entries, #our_entries) do
		local gui_entry, our_entry = gui_entries[index], our_entries[index]
		local gui = gui_entry and saved_value(gui_entry.value)
		local ours = our_entry and our_entry.dps
		if not gui_entry or not our_entry or not matches(gui, ours) then
			mismatches[#mismatches + 1] = {
				kind = "fullDps",
				stat = (gui_entry and gui_entry.stat) or (our_entry and our_entry.name),
				gui = gui,
				ours = ours,
			}
		end
	end
end

-- Compares what we computed with what the GUI saved. A stat present on only
-- one side is a mismatch, with the missing value left out.
function stats.check(data, saved)
	local mismatches = {}
	compare_map(mismatches, "player", saved.player, data.stats or {})
	compare_map(mismatches, "minion", saved.minion, data.minionStats or {})
	compare_full_dps(mismatches, saved.fullDps, data.fullDpsSkills or {})
	return { compared = saved.count, mismatches = mismatches }
end

return stats
