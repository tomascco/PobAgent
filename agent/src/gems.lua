-- Finds a gem of the loaded build and changes its level, its quality and whether it is enabled.
local tablex = require("pl.tablex")
local checks = require("checks")

local gems = {}

local invalid = checks.invalid

-- The name of a gem as PoB writes it, skipping names that are empty.
local function gem_name(gem)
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
			local name = gem_name(gem)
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
		names[#names + 1] = gem_name(gem)
	end
	return table.concat(names, ", ")
end

local function group_has_gem(group, name)
	for _, gem in ipairs(group.gemList or {}) do
		if same_gem_name(gem_name(gem), name) then
			return true
		end
	end
	return false
end

-- The gem of the change and its group, or nil and the error.
local function find_gem(skills_tab, change, place)
	local wanted = change.gem
	local groups = {}
	for _, group in ipairs(skills_tab.socketGroupList) do
		if group_has_gem(group, wanted) then
			groups[#groups + 1] = group
		end
	end
	if #groups == 0 then
		local names = gem_names(skills_tab)
		return invalid("unknown gem '" .. wanted .. "' in '" .. place .. ".gem'; gems the build has: "
			.. (#names > 0 and table.concat(names, ", ") or "none"))
	end
	if change["in"] then
		local matching = {}
		for _, group in ipairs(groups) do
			if group_has_gem(group, change["in"]) then
				matching[#matching + 1] = group
			end
		end
		if #matching == 0 then
			local descriptions = tablex.imap(group_text, groups)
			return invalid("no gem '" .. change["in"] .. "' in a group with '" .. wanted .. "' in '" .. place
				.. ".in'; groups with '" .. wanted .. "': " .. table.concat(descriptions, " | "))
		end
		groups = matching
	end
	if #groups > 1 then
		local descriptions = tablex.imap(group_text, groups)
		if change["in"] then
			return invalid("'" .. place .. ".in' '" .. change["in"] .. "' is in more than one group with '" .. wanted
				.. "'; 'in' does not choose one: " .. table.concat(descriptions, " | "))
		end
		return invalid("'" .. place .. ".gem' '" .. wanted .. "' is in more than one group; use 'in' to choose one: "
			.. table.concat(descriptions, " | "))
	end
	local group, found = groups[1], nil
	for _, gem in ipairs(group.gemList or {}) do
		if same_gem_name(gem_name(gem), wanted) then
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

-- What is wrong with a level for the gem, if anything: PoB would use the nearest one that it has.
-- A gem that PoB does not know has no levels to check.
local function level_problem(gem, level)
	local effect = gem.grantedEffect or gem.gemData and gem.gemData.grantedEffect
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

-- What `applied` tells of a gem, besides its name.
local function details_of(gem)
	return {
		level = gem.level,
		quality = gem.quality or 0,
		enabled = gem.enabled == true,
	}
end

-- Changes the gem of the change and returns what `applied` tells of it, or nil and the error.
function gems.apply(skills_tab, change, place)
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
		return invalid("'" .. place .. ".level' " .. change.level .. " does not go with '" .. gem_name(gem) .. "': "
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
	-- Also what is the same, since a change to a gem that is disabled makes no difference.
	local entry = { gem = gem_name(gem) }
	for name, value in pairs(details_of(gem)) do
		entry[name] = { before = before[name], after = value }
	end
	return entry
end

return gems
