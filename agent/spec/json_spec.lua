local spec_dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."
local json = dofile(spec_dir .. "/../src/json.lua")

describe("json encoding", function()
	it("writes values JSON cannot hold as strings", function()
		assert.are.equal('"inf"', json.encode(math.huge))
		assert.are.equal('"-inf"', json.encode(-math.huge))
		assert.are.equal('"nan"', json.encode(0 / 0))
	end)
end)
