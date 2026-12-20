-- dkjson, adapted to what the command promises to print. On its own dkjson
-- writes numbers with tostring (14 digits), turns infinite and nan into null
-- and leaves the order of the keys to chance.
local dkjson = require("dkjson")

local json = {}

local literal = {
	__tojson = function(value)
		return value.text
	end,
}

-- The shortest text that reads back as the same double.
local function number(value)
	if value ~= value then
		return "nan"
	elseif value == math.huge then
		return "inf"
	elseif value == -math.huge then
		return "-inf"
	end
	local text
	for digits = 15, 17 do
		text = string.format("%." .. digits .. "g", value)
		if tonumber(text) == value then
			break
		end
	end
	return setmetatable({ text = text }, literal)
end

local function prepare(value)
	if type(value) == "number" then
		return number(value)
	elseif type(value) ~= "table" then
		return value
	end
	local copy, keys = {}, {}
	for key, item in pairs(value) do
		copy[key] = prepare(item)
		keys[#keys + 1] = key
	end
	if type(keys[1]) == "string" then
		table.sort(keys)
		setmetatable(copy, { __jsonorder = keys })
	end
	return copy
end

function json.encode(value)
	return dkjson.encode(prepare(value))
end

return json
