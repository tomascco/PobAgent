-- Turns a loaded PoB build into plain data. The set of stats and their values
-- come from PoB's own code for saving a build, not from a list kept here.
local stats = {}

local function value_of(raw)
	if raw == nil then
		return nil
	end
	if raw == "inf" or raw == "-inf" or raw == "nan" then
		return raw
	end
	local number = tonumber(raw)
	if number then
		return number
	end
	return raw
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

	local minion_stats = {}
	local full_dps_skills = {}
	for _, child in ipairs(node) do
		if type(child) == "table" then
			local attrib = child.attrib or {}
			if child.elem == "PlayerStat" then
				data.stats[attrib.stat] = value_of(attrib.value)
			elseif child.elem == "MinionStat" then
				minion_stats[attrib.stat] = value_of(attrib.value)
			elseif child.elem == "FullDPSSkill" then
				full_dps_skills[#full_dps_skills + 1] = {
					name = attrib.stat,
					dps = value_of(attrib.value),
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
