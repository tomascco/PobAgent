-- Reads the JSON request of `trade`: checks each field and fills in the
-- defaults. What only PoB can tell, such as whether a slot, a stat or a trade id
-- exists, is checked where the query is generated.
local file = require("pl.file")
local jewels = require("jewels")
local json = require("json")

local trade_request = {}

local max_listings = 50

-- The currencies PoB offers for the maximum price, as the trade site names them.
-- Without one, the site converts the price of every listing.
local currencies = {
	"exalted", "chaos", "divine", "aug", "transmute", "regal", "vaal", "annul", "alch", "mirror",
}

-- PoB's default weights.
local function default_weights()
	return { { stat = "FullDPS", weightMult = 1 }, { stat = "TotalEHP", weightMult = 0.5 } }
end

-- The switches that are on when the request does not say. The others are off.
local on_by_default = { "includeCorrupted", "includeMirrored" }

-- A check gets a value and the name of its field, and returns the message of what
-- is wrong with it, if anything.

local function is_number(value)
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

local function text(value, name)
	if type(value) ~= "string" or not value:find("%S") then
		return "'" .. name .. "' must be a text that is not empty"
	end
end

local function boolean(value, name)
	if type(value) ~= "boolean" then
		return "'" .. name .. "' must be true or false"
	end
end

local function number(value, name)
	if not is_number(value) then
		return "'" .. name .. "' must be a number"
	end
end

local function positive(value, name)
	if not is_number(value) or value <= 0 then
		return "'" .. name .. "' must be a number above 0"
	end
end

local function whole(max)
	return function(value, name)
		if not is_number(value) or value % 1 ~= 0 or value < 1 or value > max then
			return "'" .. name .. "' must be a whole number from 1 to " .. max
		end
	end
end

local function one_of(options)
	return function(value, name)
		for _, option in ipairs(options) do
			if value == option then
				return nil
			end
		end
		return "'" .. name .. "' must be one of: " .. table.concat(options, ", ")
	end
end

-- An object with only the given fields. `prefix` goes before their names.
local function check_fields(object, checks, required, prefix)
	local names = {}
	for name in pairs(object) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		if not checks[name] then
			return "unknown field '" .. prefix .. name .. "'"
		end
		local message = checks[name](object[name], prefix .. name)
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

local function object_of(checks, required)
	return function(value, name)
		if not json.is_object(value) then
			return "'" .. name .. "' must be an object"
		end
		return check_fields(value, checks, required, name .. ".")
	end
end

local function list_of(checks, required)
	local check_item = object_of(checks, required)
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

local weights = list_of({ stat = text, weightMult = positive }, { "stat", "weightMult" })
local mods = list_of({ tradeId = text, value = number }, { "tradeId" })

-- The modes of `runes`. The other value that it takes is a list of names.
local rune_modes = { "best", "listed" }

local function runes(value, name)
	if not json.is_array(value) then
		return one_of(rune_modes)(value, name) and "'" .. name .. "' must be one of: "
			.. table.concat(rune_modes, ", ") .. ", or a list of names" or nil
	elseif #value == 0 then
		return "'" .. name .. "' must have at least one name"
	end
	for position, rune in ipairs(value) do
		local message = text(rune, name .. "[" .. position - 1 .. "]")
		if message then
			return message
		end
	end
end

local request_fields = {
	slot = text,
	statWeights = function(value, name)
		return weights(value, name) or (#value == 0 and "'" .. name .. "' must have at least one stat" or nil)
	end,
	maxPrice = positive,
	maxPriceType = one_of(currencies),
	maxLevel = whole(100),
	sockets = whole(10),
	includeCorrupted = boolean,
	includeRunes = boolean,
	includeMirrored = boolean,
	includeRunicWard = boolean,
	jewelType = one_of(jewels.types),
	requiredMods = mods,
	blockedMods = mods,
	special = object_of({ itemName = one_of(jewels.special_names) }, { "itemName" }),
	constraints = one_of({ "strict", "cap", "aggregate" }),
	limit = whole(max_listings),
	league = text,
	runes = runes,
}

local function invalid(message)
	return nil, { code = "invalid_request", message = message }
end

-- The request in a file or, with "-", in standard input.
function trade_request.load(source)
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
		return invalid("the request is not valid JSON: " .. json_err)
	elseif not json.is_object(request) then
		return invalid("the request must be a JSON object")
	end
	local message = check_fields(request, request_fields, { "slot" }, "")
	if message then
		return invalid(message)
	elseif request.maxPriceType and not request.maxPrice then
		return invalid("'maxPriceType' needs 'maxPrice'")
	end
	request.statWeights = request.statWeights or default_weights()
	request.limit = request.limit or 10
	request.runes = request.runes or "best"
	for _, name in ipairs(on_by_default) do
		if request[name] == nil then
			request[name] = true
		end
	end
	return request
end

return trade_request
