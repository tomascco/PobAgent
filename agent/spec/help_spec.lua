-- The help is written by hand in agent/help. These tests fail when it leaves out a command, an
-- option or a field that the tool takes, or when one of its examples does not run.
local dkjson = require("dkjson")
local support = require("support")

local commands = { "show", "stats", "mods", "trade", "simulate", "anoints", "weights", "open", "login" }

local function help_of(command)
	return support.read(support.root .. "/agent/help/" .. command .. ".txt")
end

local function assert_has(text, part, where)
	assert.is_truthy(text:find(part, 1, true), "no `" .. part .. "` in " .. where)
end

-- The usage of the command, as the error of a wrong call tells it.
local function usage_of(command)
	local result = support.run({ command, "--nope" }, { cold = true })
	assert.are.equal(2, result.code, result.stdout)
	return assert(support.decode(result.stdout).error.message:match("; usage: (.-); see "))
end

-- Whether the help describes the field: at the start of a line or, for one of an inner object,
-- between quotes in the form of the object.
local function describes(help, field)
	return help:find("\n +" .. field .. " ") or help:find('"' .. field .. '"', 1, true)
end

-- The requests in the examples of the help, each with the rest of its command line.
local function examples_of(command)
	local found = {}
	for request, arguments in help_of(command):gmatch("echo '([^']*)'.-pob%-agent " .. command .. " mybuild([^\n]*)") do
		found[#found + 1] = { request = request, slot = arguments:match('^ "([^"]+)"') }
	end
	local _, count = help_of(command):gsub("echo '{", "")
	assert(#found > 0 and #found == count, "not every example of " .. command .. " was found")
	return found
end

describe("pob-agent --help", function()
	after_each(support.clean_up)

	it("prints the general help, with every command", function()
		for _, flag in ipairs({ "--help", "-h" }) do
			local result = support.run({ flag })
			assert.are.equal(0, result.code, result.stdout)
			assert.are.equal(help_of("overview"), result.stdout)
			for _, command in ipairs(commands) do
				assert_has(result.stdout, "\n  " .. command .. " ", "the general help")
			end
		end
		local usage = usage_of("nope")
		for command in usage:gmatch("pob%-agent (%a+)") do
			assert_has(help_of("overview"), "\n  " .. command .. " ", "the general help")
		end
	end)

	it("prints the help of a command in any position, without PoB's sources", function()
		local exe = support.fake_root(support.temp_dir(support.on_cleanup))
		for _, command in ipairs(commands) do
			for _, args in ipairs({ { command, "--help" }, { command, "-h" }, { command, "a", "b", "--help" } }) do
				local result = support.run(args, { exe = exe })
				assert.are.equal(0, result.code, result.stdout)
				assert.are.equal(help_of(command), result.stdout)
				assert.are.equal("", result.stderr)
			end
		end
	end)

	it("keeps a text after a double dash as an argument", function()
		local result = support.run({ "mods", "--", "--help" })
		assert.are.equal(0, result.code, result.stdout)
		assert.are.same({ mods = {} }, support.decode(result.stdout))
	end)

	it("refuses an unknown command", function()
		local result = support.run({ "nope", "--help" })
		assert.are.equal(2, result.code, result.stdout)
		local message = support.decode(result.stdout).error.message
		assert_has(message, "unknown command 'nope'", message)
		assert_has(message, "; see `pob-agent --help`", message)
	end)

	it("has the usage and describes every option", function()
		for _, command in ipairs(commands) do
			local usage, help = usage_of(command), help_of(command)
			assert_has(help, "\nUsage: " .. usage .. "\n", "the help of " .. command)
			local rest = help:gsub("\nUsage: [^\n]*", "")
			for option in usage:gmatch("%-%-[%a-]+") do
				assert_has(rest, option, "the help of " .. command .. ", besides its usage")
			end
		end
	end)

	it("describes every field of the requests", function()
		-- The error of an unknown field lists those that are valid.
		local nope = { nope = 1 }
		local cases = {
			trade = {
				nope, { statWeights = { nope } }, { requiredMods = { nope } }, { blockedMods = { nope } },
				{ special = nope },
			},
			simulate = {
				nope, { changes = { { slot = "Belt", nope = 1 } } }, { changes = { { gem = "Despair", nope = 1 } } },
				{ changes = { { slot = "Belt", listing = nope } } },
			},
			anoints = { nope, { statWeights = { nope } }, { listing = nope } },
			weights = { nope, { statWeights = { nope } } },
		}
		for command, requests in pairs(cases) do
			local help = help_of(command)
			for _, request in ipairs(requests) do
				local args = { command, support.fixture, "--request", support.request_file(request) }
				if command == "weights" then
					table.insert(args, 3, "Ring 1")
				end
				local err = support.error_of(support.run(args))
				assert.are.equal("invalid_request", err.code)
				local fields = err.message:match("^unknown field .-; fields: (.-); see `pob%-agent " .. command .. " %-%-help`$")
				assert.is_truthy(fields, err.message)
				for field in fields:gmatch("[^, ]+") do
					assert.is_truthy(describes(help, field), "no field `" .. field .. "` in the help of " .. command)
				end
			end
		end
	end)

	it("has examples that run", function()
		local folder = support.temp_dir(support.on_cleanup)
		support.write(folder .. "/ring1.out.json", dkjson.encode({ listings = { {
			item = "Rarity: RARE\nTest Loop\nIron Ring\nImplicits: 0\n+30 to maximum Life",
			seller = "Seller#1234",
			price = { amount = 1, currency = "exalted" },
			url = "https://www.pathofexile.com/trade2/search/poe2/Standard/abc",
		} } }))
		local runs = {}
		for _, command in ipairs({ "trade", "simulate", "anoints", "weights" }) do
			for _, example in ipairs(examples_of(command)) do
				local args = { command, support.fixture, "--request", support.request_file(example.request) }
				if command == "trade" then
					args[#args + 1] = "--query-only"
				elseif command == "weights" then
					assert(example.slot, "no slot in the example of weights")
					table.insert(args, 3, example.slot)
				end
				runs[#runs + 1] = { args, { cwd = folder } }
			end
		end
		for index, result in ipairs(support.run_all(runs)) do
			assert.are.equal(0, result.code, table.concat(runs[index][1], " ") .. ": " .. result.stdout)
		end
	end)

	it("has searches of mods that find some", function()
		local count = 0
		for text in help_of("mods"):gmatch('\n  pob%-agent mods "([^"]+)"') do
			count = count + 1
			local result = support.run({ "mods", text })
			assert.are.equal(0, result.code, result.stdout)
			assert.is_true(#support.decode(result.stdout).mods > 0, "nothing found for " .. text)
		end
		assert.is_true(count > 0)
	end)
end)
