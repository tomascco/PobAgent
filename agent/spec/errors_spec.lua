local spec_dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") or "."
local support = dofile(spec_dir .. "/support.lua")
local decode = support.decode

local function error_of(result)
	local output = decode(result.stdout)
	assert.is_not_nil(output.error, "expected a JSON error")
	return output.error
end

describe("pob-agent errors", function()
	it("exits 2 with a JSON error on wrong usage", function()
		local cases = {
			{ {}, "missing command" },
			{ { "unknown" }, "unknown command" },
			{ { "stats" }, "missing build" },
			{ { "stats", "--check" }, "unknown option" },
			{ { "stats", "a.xml", "extra" }, "unexpected argument" },
		}
		for _, case in ipairs(cases) do
			local result = support.run(case[1])
			assert.are.equal(2, result.code, case[2])
			local error_output = error_of(result)
			assert.are.equal("usage", error_output.code, case[2])
			assert.is_truthy(error_output.message:match(case[2]), case[2] .. ": " .. error_output.message)
		end
	end)

	it("exits 1 when the file does not exist", function()
		local result = support.run({ "stats", support.root .. "/does not exist.xml" })
		assert.are.equal(1, result.code)
		assert.are.equal("file_not_found", error_of(result).code)
	end)

	it("exits 1 without calling it missing when the build cannot be read", function()
		local dir = support.temp_dir()
		finally(function()
			support.remove(dir)
		end)
		local folder = dir .. "/folder.xml"
		assert(os.execute("mkdir " .. support.quote(folder)) == 0)

		local result = support.run({ "stats", folder })
		assert.are.equal(1, result.code)
		local error_output = error_of(result)
		assert.are.equal("file_unreadable", error_output.code)
		assert.is_truthy(error_output.message:match("Is a directory"), error_output.message)
	end)

	it("says to fetch the submodule when PoB's sources are missing", function()
		local dir = support.temp_dir()
		finally(function()
			support.remove(dir)
		end)
		local exe = support.fake_root(dir)

		local result = support.run({ "stats", support.fixture }, { cwd = dir, exe = exe })
		assert.are.equal(1, result.code)
		local error_output = error_of(result)
		assert.are.equal("pob_missing", error_output.code)
		assert.is_truthy(error_output.message:match("git submodule update %-%-init"), error_output.message)
	end)

	it("reports a PoB start failure without waiting for a key", function()
		local dir = support.temp_dir()
		finally(function()
			support.remove(dir)
		end)
		local exe = support.fake_root(dir)
		assert(os.execute("mkdir -p " .. support.quote(dir .. "/pob/src/Modules") .. " "
			.. support.quote(dir .. "/pob/runtime/lua")) == 0)

		-- The real PoB entry files, with an xml stub and a Main module that
		-- returns no object: PoB's own wrapper prints a prompt and reads a key.
		for _, name in ipairs({ "_SimpleGraphic.def.lua", "Launch.lua", "HeadlessWrapper.lua" }) do
			support.copy(support.root .. "/pob/src/" .. name, dir .. "/pob/src/" .. name)
		end
		support.write(dir .. "/pob/src/xml.lua", "return { LoadXMLFile = function() return nil end }\n")
		support.write(dir .. "/pob/src/Modules/Main.lua", "return nil\n")

		-- Standard input stays open, as in a terminal: a read would block until
		-- the timeout (exit 124).
		local result = support.run({ "stats", support.fixture }, {
			cwd = dir,
			exe = exe,
			timeout = "20",
			stdin_open = true,
		})
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		local error_output = error_of(result)
		assert.are.equal("pob_start_failed", error_output.code)
		assert.is_truthy(error_output.message:match("Error loading main script"), error_output.message)
	end)
end)
