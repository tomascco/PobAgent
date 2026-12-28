-- Reads the JSON request of `anoints`: checks each field and brings the listing that it names.
-- What only PoB can tell, such as whether a slot or a stat exists, is checked in anoints.lua.
local checks = require("checks")
local constraints = require("constraints")
local saved_result = require("saved_result")
local trade_query = require("trade_query")

local anoints_request = {}

local request_fields = {
	slot = checks.text,
	statWeights = checks.stat_weights,
	constraints = constraints.check,
	limit = checks.whole(1, 50),
	item = checks.text,
	listing = checks.listing_reference,
}

local function defaults(request)
	request.slot = request.slot or "Amulet"
	request.statWeights = request.statWeights or trade_query.default_weights()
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
