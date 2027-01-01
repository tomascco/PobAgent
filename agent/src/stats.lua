-- Turns a loaded PoB build into plain data. The set of stats comes from PoB's
-- own code for saving a build, not from a list kept here.
local tablex = require("pl.tablex")

local stats = {}

-- The number that a value is or that its text writes; any other value as it is.
local function numeric_or_raw(raw)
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

-- The name of the skill that PoB takes as the main one, which may be one that a support triggers, or
-- nil when it has none.
function stats.main_skill(build)
	local calcs_tab = build.calcsTab
	local main_skill = calcs_tab and calcs_tab.mainEnv and calcs_tab.mainEnv.player and calcs_tab.mainEnv.player.mainSkill
	local ok, name = pcall(function()
		return calcs_tab.calcs.getActiveSkillDisplayName(main_skill)
	end)
	return main_skill and ok and name or nil
end

-- Save writes each value with tostring, which keeps 14 significant digits.
-- The values are read again from PoB's output instead, at full precision;
-- the saved text is the fallback for a stat this module cannot trace back.
function stats.from_build(build, name)
	local node = { elem = "Build" }
	build:Save(node)

	local data = {
		build = {
			name = name,
			class = node.attrib and node.attrib.className,
			ascendancy = node.attrib and node.attrib.ascendClassName,
			level = node.attrib and tonumber(node.attrib.level),
			mainSkill = stats.main_skill(build),
		},
		stats = {},
	}

	local calcs_tab = build.calcsTab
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
				data.stats[attrib.stat] = value or numeric_or_raw(attrib.value)
			elseif child.elem == "MinionStat" then
				local value = minion_output[attrib.stat]
				if type(value) ~= "number" then
					value = numeric_or_raw(attrib.value)
				end
				minion_stats[attrib.stat] = value
			elseif child.elem == "FullDPSSkill" then
				-- Save writes one entry per SkillDPS item, in order.
				local skill = skill_dps[#full_dps_skills + 1]
				local dps = skill and type(skill.dps) == "number" and skill.dps * (skill.count or 1)
				full_dps_skills[#full_dps_skills + 1] = {
					name = attrib.stat,
					dps = dps or numeric_or_raw(attrib.value),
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

-- Adds to what from_build() returned the versions of the PoB that the tool runs and of the owner's
-- `portable`, each nil when not known, and a warning when both are known and differ.
function stats.add_versions(data, tool, portable)
	data.pobVersion = { tool = tool or "?", portable = portable }
	if tool and portable and tool ~= portable then
		data.warnings = {
			"this tool runs PoB " .. tool .. " and the owner's PoB is " .. portable
				.. ", so these numbers may not be those of PoB's window",
		}
	end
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
				saved.fullDps[#saved.fullDps + 1] = {
					name = attrib.stat,
					dps = attrib.value,
					skillPart = attrib.skillPart,
					source = attrib.source,
				}
				saved.count = saved.count + 1
			end
		end
	end
	return saved
end

-- Either value may be the text of a number. A number matches when the relative
-- difference is at most 1e-6. Infinity matches only infinity of the same sign; nan
-- matches nan.
local function matches(left_value, right_value)
	local left, right = tonumber(left_value), tonumber(right_value)
	if left == nil or right == nil then
		return left_value == right_value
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

-- Whether two values are the same, with no tolerance; nan is the same as nan.
local function identical(left, right)
	return left == right or left ~= left and right ~= right
end

-- The two ways to compare: the names of the fields with the left and the right value of a
-- difference, and what tells that two values are the same. The file has rounded values,
-- so the check has a tolerance.
local check_rule = { fields = { "gui", "ours" }, same = matches }
local change_rule = { fields = { "before", "after" }, same = identical }

-- Adds the entry to the differences, with the two values, unless they are the same. A
-- missing value is left out.
local function add_difference(differences, rule, entry, left, right)
	if left ~= nil and right ~= nil and rule.same(left, right) then
		return
	end
	entry[rule.fields[1]] = numeric_or_raw(left)
	entry[rule.fields[2]] = numeric_or_raw(right)
	differences[#differences + 1] = entry
end

local function compare_map(differences, rule, kind, left_stats, right_stats)
	local names = tablex.keys(tablex.merge(left_stats, right_stats, true))
	table.sort(names)
	for _, name in ipairs(names) do
		add_difference(differences, rule, { kind = kind, stat = name }, left_stats[name], right_stats[name])
	end
	return #names
end

-- Save writes one FullDPSSkill per skill counted in Full DPS: its name (with
-- the count in front when it is not 1), the skill part and the source. The
-- three together identify an entry; entries identical in all three are paired
-- in the order Save wrote them. Each pair is one stat compared, and an entry
-- present on only one side is a difference, so there are never more differences
-- than stats compared. An entry without a name is not one with an empty name: the
-- file always has a name, so in the check it never has a pair.
local function full_dps_key(entry)
	local name = entry.name and "named " .. entry.name or ""
	return table.concat({ name, entry.skillPart or "", entry.source or "" }, "\0")
end

local function compare_full_dps(differences, rule, left_entries, right_entries)
	local groups, keys = {}, {}
	local compared = 0
	local function add_side(side, entries)
		for _, entry in ipairs(entries) do
			local key = full_dps_key(entry)
			if not groups[key] then
				groups[key] = { entry = entry, left = {}, right = {} }
				keys[#keys + 1] = key
			end
			table.insert(groups[key][side], entry.dps)
		end
	end
	add_side("left", left_entries)
	add_side("right", right_entries)
	table.sort(keys)
	for _, key in ipairs(keys) do
		local group = groups[key]
		for index = 1, math.max(#group.left, #group.right) do
			compared = compared + 1
			add_difference(differences, rule, {
				kind = "fullDps",
				stat = group.entry.name,
				skillPart = group.entry.skillPart or "",
				source = group.entry.source or "",
			}, group.left[index], group.right[index])
		end
	end
	return compared
end

-- Compares two sides, each with the maps `player` and `minion` and the list `fullDps`.
-- Returns the differences by the rule and how many stats were compared.
local function compare(left, right, rule)
	local differences = {}
	local compared = compare_map(differences, rule, "player", left.player, right.player)
	compared = compared + compare_map(differences, rule, "minion", left.minion, right.minion)
	compared = compared + compare_full_dps(differences, rule, left.fullDps, right.fullDps)
	return differences, compared
end

-- What from_build() returned, as a side of compare().
local function side_of(data)
	return { player = data.stats, minion = data.minionStats or {}, fullDps = data.fullDpsSkills or {} }
end

-- Compares what we computed with what the GUI saved. A stat present on only
-- one side is a mismatch, with the missing value left out. `compared` counts
-- the distinct player and minion stats and the Full DPS entries paired, not
-- the tags the file happens to hold; each mismatch is one of them.
function stats.check(data, saved)
	local mismatches, compared = compare(saved, side_of(data), check_rule)
	return { compared = compared, mismatches = mismatches }
end

-- The stats that differ at all between two results of from_build(), as a list with the
-- `kind` and the name (`stat`) of each and its value `before` and `after`.
function stats.changes(before, after)
	return (compare(side_of(before), side_of(after), change_rule))
end

return stats
