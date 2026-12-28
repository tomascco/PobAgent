-- Reads the JSON request of `weights` and checks each field. What only PoB can tell, such as
-- whether a stat exists, is checked in weights.lua.
local checks = require("checks")
local trade_query = require("trade_query")

local weights_request = {}

local request_fields = {
	statWeights = checks.stat_weights,
	limit = checks.whole(1, 50),
}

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
	return request
end

return weights_request
