-- Reads the JSON request of a command and checks its fields, and has the checks for other JSON that
-- the tool is given. What only PoB can tell, such as whether a slot exists, is checked where the
-- request is used.
local file = require("pl.file")
local tablex = require("pl.tablex")
local json = require("json")

local checks = {}

-- A check gets a value and the name of its field, and returns the message of what
-- is wrong with it, if anything.

local function is_number(value)
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

function checks.text(value, name)
	if type(value) ~= "string" or not value:find("%S") then
		return "'" .. name .. "' must be a text that is not empty"
	end
end

function checks.boolean(value, name)
	if type(value) ~= "boolean" then
		return "'" .. name .. "' must be true or false"
	end
end

function checks.number(value, name)
	if not is_number(value) then
		return "'" .. name .. "' must be a number"
	end
end

function checks.positive(value, name)
	if not is_number(value) or value <= 0 then
		return "'" .. name .. "' must be a number above 0"
	end
end

-- Without a `max`, any number from `min` on.
function checks.whole(min, max)
	return function(value, name)
		if not is_number(value) or value % 1 ~= 0 or value < min or max and value > max then
			return "'" .. name .. "' must be a whole number from " .. min .. (max and " to " .. max or " on")
		end
	end
end

function checks.one_of(options)
	return function(value, name)
		for _, option in ipairs(options) do
			if value == option then
				return nil
			end
		end
		return "'" .. name .. "' must be one of: " .. table.concat(options, ", ")
	end
end

-- An object with only the given fields. `prefix` goes before their names, and
-- `unknown_suffix` after the name of one that does not belong, before the list of those that do.
local function check_fields(object, fields, required, prefix, unknown_suffix)
	local names = {}
	for name in pairs(object) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		if not fields[name] then
			local known = tablex.keys(fields)
			table.sort(known)
			return "unknown field '" .. prefix .. name .. "'" .. (unknown_suffix or "") .. "; fields: "
				.. table.concat(known, ", ")
		end
		local message = fields[name](object[name], prefix .. name)
		if message then
			return message
		end
	end
	for _, name in ipairs(required) do
		if object[name] == nil then
			return "missing field '" .. prefix .. name .. "'"
		end
	end
end

-- Checks the fields of an object that is already known to be one.
function checks.fields_of(fields, required, unknown_suffix)
	return function(value, name)
		return check_fields(value, fields, required, name .. ".", unknown_suffix)
	end
end

-- An object that passes the check.
function checks.object(check)
	return function(value, name)
		if not json.is_object(value) then
			return "'" .. name .. "' must be an object"
		end
		return check(value, name)
	end
end

function checks.object_of(fields, required)
	return checks.object(checks.fields_of(fields, required))
end

function checks.list_of(check_item)
	return function(value, name)
		if not json.is_array(value) then
			return "'" .. name .. "' must be a list"
		end
		for position, item in ipairs(value) do
			-- Counted from zero, as in a JSON path.
			local message = check_item(item, name .. "[" .. position - 1 .. "]")
			if message then
				return message
			end
		end
	end
end

-- A list that passes the check and is not empty, of what `noun` says.
function checks.non_empty(check, noun)
	return function(value, name)
		return check(value, name) or (#value == 0 and "'" .. name .. "' must have at least one " .. noun or nil)
	end
end

-- An error of the request, as nil and the error.
function checks.invalid(message)
	return nil, { code = "invalid_request", message = message }
end

-- PoB's weights of the stats that score a build, as the requests take them.
checks.stat_weights = checks.non_empty(checks.list_of(checks.object_of({
	stat = checks.text,
	weightMult = checks.positive,
}, { "stat", "weightMult" })), "stat")

-- A saved listing of a search, by its result file and its position in it.
checks.listing_reference = checks.object_of({
	result = checks.text,
	position = checks.whole(1),
}, { "result", "position" })

-- The request in a file or, with "-", in standard input, with only the given fields. Or nil
-- and the error.
function checks.load(source, fields, required)
	local content, read_err
	if source == "-" then
		content, read_err = io.stdin:read("*a")
	else
		content, read_err = file.read(source)
	end
	if not content then
		return nil, { code = "request_unreadable", message = "cannot read the request: " .. tostring(read_err) }
	end
	local request, json_err = json.decode(content)
	if json_err then
		return checks.invalid("the request is not valid JSON: " .. json_err)
	elseif not json.is_object(request) then
		return checks.invalid("the request must be a JSON object")
	end
	local message = check_fields(request, fields, required, "")
	if message then
		return checks.invalid(message)
	end
	return request
end

return checks
