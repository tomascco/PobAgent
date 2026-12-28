-- Reads the JSON request of `trade`: checks each field and fills in the
-- defaults. What only PoB can tell, such as whether a slot, a stat or a trade id
-- exists, is checked where the query is generated.
local checks = require("checks")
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

local list_of, object_of, one_of = checks.list_of, checks.object_of, checks.one_of
local non_empty, whole = checks.non_empty, checks.whole
local text, boolean, positive = checks.text, checks.boolean, checks.positive

local weights = non_empty(list_of(object_of({ stat = text, weightMult = positive }, { "stat", "weightMult" })), "stat")
local mods = list_of(object_of({ tradeId = text, value = checks.number }, { "tradeId" }))
local names = non_empty(list_of(text), "name")

local function runes(value, name)
	if json.is_array(value) then
		return names(value, name)
	elseif value ~= "best" and value ~= "listed" then
		return "'" .. name .. "' must be one of: best, listed, or a list of names"
	end
end

local request_fields = {
	slot = text,
	statWeights = weights,
	maxPrice = positive,
	maxPriceType = one_of(currencies),
	maxLevel = whole(1, 100),
	sockets = whole(1, 10),
	includeCorrupted = boolean,
	includeRunes = boolean,
	includeMirrored = boolean,
	includeRunicWard = boolean,
	jewelType = one_of(jewels.types),
	requiredMods = mods,
	blockedMods = mods,
	special = object_of({ itemName = one_of(jewels.special_names) }, { "itemName" }),
	constraints = one_of({ "strict", "cap", "aggregate" }),
	limit = whole(1, max_listings),
	league = text,
	runes = runes,
}

-- The request in a file or, with "-", in standard input.
function trade_request.load(source)
	local request, request_err = checks.load(source, request_fields, { "slot" })
	if not request then
		return nil, request_err
	elseif request.maxPriceType and not request.maxPrice then
		return checks.invalid("'maxPriceType' needs 'maxPrice'")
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
