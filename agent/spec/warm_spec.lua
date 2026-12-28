-- The other specs trust warm.lua: a run on the PoB that it keeps loaded has to give what the
-- executable gives.
local support = require("support")

describe("a run on the loaded PoB", function()
	after_each(support.clean_up)

	local function assert_same(args, options)
		options = options or {}
		-- The first run must leave nothing for the second one.
		local first, second = support.run(args, options), support.run(args, options)
		options.cold = true
		local cold = support.run(args, options)
		for _, warm in ipairs({ first, second }) do
			assert.are.equal(cold.code, warm.code, warm.stdout .. warm.stderr)
			assert.are.equal(cold.stdout, warm.stdout)
		end
		return cold
	end

	it("prints the same stats and ends with the same code", function()
		assert.are.equal(0, assert_same({ "stats", support.fixture, "--check" }).code)
		local changed = support.build_file(support.with_custom_mod("50% increased maximum Life"))
		assert.are.equal(3, assert_same({ "stats", changed, "--check" }).code)
	end)

	it("prints the same query", function()
		local folder = support.temp_dir(support.on_cleanup)
		support.write(folder .. "/request.json", '{"slot": "Ring 1"}')
		local args = { "trade", support.fixture, "--request", "request.json", "--query-only" }
		assert.are.equal(0, assert_same(args, { cwd = folder }).code)
	end)

	it("fails in the same way, also when LUA_INIT breaks the tool", function()
		assert.are.equal(1, assert_same({ "stats", "/nowhere.xml" }).code)
		local args, env = { "stats", support.fixture }, { LUA_INIT = "os.exit(7)" }
		assert.are.equal(7, assert_same(args, { env = env }).code)
	end)
end)
