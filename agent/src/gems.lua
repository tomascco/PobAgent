-- Finds a gem of the loaded build and changes its level, its quality and whether it is enabled.
local tablex = require("pl.tablex")
local checks = require("checks")

local gems = {}

local invalid = checks.invalid

-- The name of a gem as PoB writes it, skipping names that are empty.
function gems.gem_name(gem)
	local name = gem.nameSpec
	if name and name:match("%S") then
		return name
	end
	name = gem.gemData and gem.gemData.name
	if name and name:match("%S") then
		return name
	end
	name = gem.grantedEffect and gem.grantedEffect.name
	return name and name:match("%S") and name or ""
end

local function same_gem_name(left, right)
	return left:lower() == right:lower()
end

-- The names that the gems of the active skill set have, sorted.
local function gem_names(skills_tab)
	local seen, names = {}, {}
	for _, group in ipairs(skills_tab.socketGroupList) do
		for _, gem in ipairs(group.gemList or {}) do
			local name = gems.gem_name(gem)
			if name:match("%S") and not seen[name:lower()] then
				seen[name:lower()] = true
				names[#names + 1] = name
			end
		end
	end
	table.sort(names, function(left, right)
		return left:lower() < right:lower()
	end)
	return names
end

-- The gems of a socket group as a text, to tell the groups apart.
local function group_text(group)
	local names = {}
	for _, gem in ipairs(group.gemList or {}) do
		names[#names + 1] = gems.gem_name(gem)
	end
	return table.concat(names, ", ")
end

local function describe(groups)
	return table.concat(tablex.imap(group_text, groups), " | ")
end

-- Those of the socket groups that have a gem with the name.
local function groups_with(groups, name)
	return tablex.filter(groups, function(group)
		return tablex.find_if(group.gemList or {}, function(gem)
			return same_gem_name(gems.gem_name(gem), name)
		end) ~= nil
	end)
end

-- The gem of the change and its group, or nil and the error.
local function find_gem(skills_tab, change, place)
	local wanted, mate = change.gem, change["in"]
	local groups = groups_with(skills_tab.socketGroupList, wanted)
	if #groups == 0 then
		local names = gem_names(skills_tab)
		return invalid("unknown gem '" .. wanted .. "' in '" .. place .. ".gem'; gems the build has: "
			.. (#names > 0 and table.concat(names, ", ") or "none"))
	end
	if mate then
		local matching = groups_with(groups, mate)
		if #matching == 0 then
			return invalid("no gem '" .. mate .. "' in a group with '" .. wanted .. "' in '" .. place
				.. ".in'; groups with '" .. wanted .. "': " .. describe(groups))
		end
		groups = matching
	end
	if #groups > 1 then
		return invalid((mate and "'" .. place .. ".in' '" .. mate .. "' is in more than one group with '" .. wanted
			.. "'; 'in' does not choose one: "
			or "'" .. place .. ".gem' '" .. wanted .. "' is in more than one group; use 'in' to choose one: ")
			.. describe(groups))
	end
	local group, found = groups[1], nil
	for _, gem in ipairs(group.gemList or {}) do
		if same_gem_name(gems.gem_name(gem), wanted) then
			if found then
				return invalid("'" .. place .. ".gem' '" .. wanted .. "' is in the same group more than once: "
					.. group_text(group))
			end
			found = gem
		end
	end
	return found, group
end

-- What grants the gem to the build, or nil for one that the owner put there. PoB makes the first
-- gem of a group that has a source again when it calculates or loads the build, and all those of
-- the explosions, so a change to one would not last.
local function granted_by(group, gem)
	if not group.source or gem ~= group.gemList[1] and group.source ~= "Explode" then
		return nil
	elseif group.sourceItem then
		return "the item '" .. group.sourceItem.name .. "'"
	end
	return group.sourceNode and "the passive tree" or "PoB"
end

-- What PoB knows of what the gem does, or nil when it does not know the gem.
function gems.effect_of(gem)
	return gem.grantedEffect or gem.gemData and gem.gemData.grantedEffect
end

-- What is wrong with a level for the gem, if anything: PoB would use the nearest one that it has.
-- A gem that PoB does not know has no levels to check.
local function level_problem(gem, level)
	local effect = gems.effect_of(gem)
	if not effect or effect.levels[level] then
		return nil
	end
	local levels = tablex.keys(effect.levels)
	table.sort(levels)
	if #levels == 1 then
		return "its only level is " .. levels[1]
	end
	return "its levels are " .. levels[1] .. " to " .. levels[#levels]
end

-- Why PoB does not count the gem, whatever its own state is, or nil when it does. The group of the
-- main skill counts also when it is disabled.
local function idle_reason(skills_tab, group, gem)
	if not gems.effect_of(gem) then
		return "PoB does not know it"
	elseif not group.enabled and group ~= skills_tab.socketGroupList[skills_tab.build.mainSocketGroup] then
		return "its group is disabled in the build"
	end
end

-- What `applied` tells of a gem, besides its name.
local function details_of(gem)
	return {
		level = gem.level,
		quality = gem.quality or 0,
		enabled = gem.enabled == true,
	}
end

-- Changes the gem of the change and returns what `applied` tells of it, or nil and the error. Adds
-- to the `warnings` when the gem does not count.
function gems.apply(skills_tab, change, place, warnings)
	local gem, group = find_gem(skills_tab, change, place)
	if not gem then
		return nil, group
	end
	local source = granted_by(group, gem)
	if source then
		return invalid("'" .. place .. ".gem' '" .. change.gem .. "' cannot be changed: it is granted by " .. source)
	end
	local problem = change.level and level_problem(gem, change.level)
	if problem then
		return invalid("'" .. place .. ".level' " .. change.level .. " does not go with '" .. gems.gem_name(gem) .. "': "
			.. problem)
	end
	local before = details_of(gem)
	if change.level ~= nil then
		gem.level = change.level
	end
	if change.quality ~= nil then
		gem.quality = change.quality
	end
	if change.enabled ~= nil then
		gem.enabled = change.enabled
	end
	skills_tab:ProcessSocketGroup(group)
	local reason = idle_reason(skills_tab, group, gem)
	if reason then
		table.insert(warnings, gems.gem_name(gem) .. " does not count: " .. reason)
	end
	-- Also what is the same, since a change to a gem that is disabled makes no difference.
	local entry = { gem = gems.gem_name(gem) }
	for name, value in pairs(details_of(gem)) do
		entry[name] = { before = before[name], after = value }
	end
	return entry
end

return gems
