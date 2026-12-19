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

local function count_keys(tbl)
	local count = 0
	for _ in pairs(tbl) do
		count = count + 1
	end
	return count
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

	if count_keys(minion_stats) > 0 then
		data.minionStats = minion_stats
	end
	if #full_dps_skills > 0 then
		data.fullDpsSkills = full_dps_skills
	end
	return data
end

return stats
