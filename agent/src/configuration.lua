-- The options set in PoB's configuration, those that its Configuration view marks as changed.
-- luacheck: globals StripEscapes
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")

local configuration = {}

-- The title that PoB itself gives to a group of custom modifiers.
local untitled = "Default"

-- The names of the options that have a value, in the order of PoB's view. The ones that PoB does
-- not know, such as those of another version, come last. Also returns PoB's labels, by name.
local function names_and_labels(input)
	local names, labels, known = {}, {}, {}
	for _, option in ipairs(require("Modules.ConfigOptions")) do
		if option.var and not known[option.var] then
			known[option.var] = true
			labels[option.var] = option.label
			if input[option.var] ~= nil then
				names[#names + 1] = option.var
			end
		end
	end
	local unknown = tablex.filter(tablex.keys(input), function(name)
		return not known[name]
	end)
	table.sort(unknown)
	return tablex.insertvalues(names, unknown), labels
end

-- The text without PoB's colours, or nil when it has none.
local function plain(text)
	local stripped = type(text) == "string" and stringx.strip(StripEscapes(text)) or ""
	return stripped ~= "" and stripped or nil
end

-- The options of the active set that differ from PoB's default, each with `name`, `label` when
-- PoB has one and `value`. Each group of custom modifiers is one more, with its text as `value`.
function configuration.of(build)
	local config_tab = build.configTab
	local set = config_tab.configSets[config_tab.activeConfigSetId]
	local options = {}
	local names, labels = names_and_labels(set.input)
	for _, name in ipairs(names) do
		local value = set.input[name]
		if value ~= config_tab:GetDefaultState(name, type(value)) then
			options[#options + 1] = { name = name, label = plain(labels[name]), value = value }
		end
	end
	for _, group in ipairs(set.customModsList or {}) do
		local text = plain(group.text)
		if text then
			local option = { name = "customMods", value = text }
			if group.title ~= untitled then
				option.label = plain(group.title)
			end
			if group.enabled == false then
				option.enabled = false
			end
			options[#options + 1] = option
		end
	end
	return options
end

return configuration
