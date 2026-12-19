-- JSON encoding for the command line. Small on purpose: the command must be
-- able to print an error even when PoB's sources are missing, so it cannot
-- depend on PoB's own libraries.
local json = {}

local function encode_string(value)
	local escaped = value:gsub('[%c"\\]', function(char)
		if char == '"' then
			return '\\"'
		elseif char == "\\" then
			return "\\\\"
		elseif char == "\n" then
			return "\\n"
		elseif char == "\r" then
			return "\\r"
		elseif char == "\t" then
			return "\\t"
		end
		return string.format("\\u%04x", char:byte())
	end)
	return '"' .. escaped .. '"'
end

-- The shortest text that reads back as the same double: full precision
-- without the noise %.17g adds to values like 0.1. 17 digits always do.
local function encode_number(value)
	for digits = 15, 16 do
		local text = string.format("%." .. digits .. "g", value)
		if tonumber(text) == value then
			return text
		end
	end
	return string.format("%.17g", value)
end

local function is_array(value)
	local count = 0
	for key in pairs(value) do
		if type(key) ~= "number" then
			return false
		end
		count = count + 1
	end
	if count == 0 then
		return false
	end
	for index = 1, count do
		if value[index] == nil then
			return false
		end
	end
	return true
end

local function encode_value(value)
	local kind = type(value)
	if kind == "nil" then
		return "null"
	elseif kind == "boolean" then
		return tostring(value)
	elseif kind == "number" then
		if value ~= value then
			return '"nan"'
		elseif value == math.huge then
			return '"inf"'
		elseif value == -math.huge then
			return '"-inf"'
		end
		return encode_number(value)
	elseif kind == "string" then
		return encode_string(value)
	elseif kind == "table" then
		local parts = {}
		if is_array(value) then
			for index = 1, #value do
				parts[index] = encode_value(value[index])
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for key in pairs(value) do
			if type(key) ~= "string" then
				error("cannot encode a table with a non-string key")
			end
			keys[#keys + 1] = key
		end
		table.sort(keys)
		for index, key in ipairs(keys) do
			parts[index] = encode_string(key) .. ":" .. encode_value(value[key])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("cannot encode a value of type " .. kind)
end

function json.encode(value)
	return encode_value(value)
end

return json
