-- Reads the JSON request of `anoints`: checks each field and brings the listing that it names.
-- What only PoB can tell, such as whether a slot or a stat exists, is checked in anoints.lua.
local checks = require("checks")
local saved_result = require("saved_result")

local anoints_request = {}

-- PoB's default weights, as in `trade`.
local function default_weights()
	return { { stat = "FullDPS", weightMult = 1 }, { stat = "TotalEHP", weightMult = 0.5 } }
end

local list_of, object_of, one_of = checks.list_of, checks.object_of, checks.one_of
local non_empty, whole = checks.non_empty, checks.whole
local text, positive = checks.text, checks.positive

local weights = non_empty(list_of(object_of({ stat = text, weightMult = positive }, { "stat", "weightMult" })), "stat")

local request_fields = {
	slot = text,
	statWeights = weights,
	constraints = one_of({ "strict", "cap", "aggregate" }),
	limit = whole(1, 50),
	item = text,
	listing = object_of({ result = text, position = whole(1) }, { "result", "position" }),
}

local function defaults(request)
	request.slot = request.slot or "Amulet"
	request.statWeights = request.statWeights or default_weights()
	request.limit = request.limit or 10
	return request
end

-- The request in a file or, with "-", in standard input, or the default one when there is no
-- source. Its `listing` is what saved_result.to_equip() returned.
function anoints_request.load(source)
	if not source then
		return defaults({})
	end
	local request, request_err = checks.load(source, request_fields, {})
	if not request then
		return nil, request_err
	elseif request.item and request.listing then
		return checks.invalid("'request' has both 'item' and 'listing'")
	end
	if request.listing then
		local listing, listing_err = saved_result.to_equip(request.listing.result, request.listing.position)
		if not listing then
			listing_err.message = "'listing': " .. listing_err.message
			return nil, listing_err
		end
		request.listing = listing
	end
	return defaults(request)
end

return anoints_request
