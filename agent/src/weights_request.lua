-- Reads the JSON request of `weights` and checks each field. What only PoB can tell, such as
-- whether a stat exists, is checked in weights.lua.
local checks = require("checks")
local trade_query = require("trade_query")

local weights_request = {}

local request_fields = {
	statWeights = checks.stat_weights,
	limit = checks.whole(1),
	includeRunicWard = checks.boolean,
}

-- Without Runic Ward every mod is worth nothing by a weight of `Ward`, which would look like a result.
local function check_runic_ward(request)
	for position, weight in ipairs(request.statWeights) do
		if weight.stat == "Ward" and not request.includeRunicWard then
			return checks.invalid("'statWeights[" .. position - 1
				.. "].stat' is 'Ward', which needs 'includeRunicWard': true")
		end
	end
	return request
end

-- The request in a file or, with "-", in standard input, or the default one when there is no
-- source. Or nil and the error.
function weights_request.load(source)
	local request = {}
	if source then
		local loaded, request_err = checks.load(source, request_fields, {})
		if not loaded then
			return nil, request_err
		end
		request = loaded
	end
	request.statWeights = request.statWeights or trade_query.default_weights()
	request.limit = request.limit or 20
	return check_runic_ward(request)
end

return weights_request
