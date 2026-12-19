local source = debug.getinfo(1, "S").source:sub(2)
local spec_dir = source:match("^(.*)/[^/]*$") or "."
package.path = spec_dir .. "/?.lua;" .. package.path
local support = require("support")

local function decode(text)
	return support.decode(text)
end

local function error_of(result)
	local output = decode(result.stdout)
	assert.is_not_nil(output.error, "expected a JSON error")
	return output.error
end

local fixture_xml = support.read(support.fixture)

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

	it("refuses a file that is not a PoE2 build", function()
		local dir = support.temp_dir()
		local cases = {
			{ "not xml.xml", "hello, this is not xml" },
			{ "wrong root.xml", fixture_xml:gsub("PathOfBuilding2", "PathOfBuilding") },
			{ "broken.xml", fixture_xml:sub(1, 1000) },
			{ "empty.xml", "" },
		}
		for _, case in ipairs(cases) do
			local path = dir .. "/" .. case[1]
			support.write(path, case[2])
			local result = support.run({ "stats", path })
			assert.are.equal(1, result.code, case[1])
			assert.are.equal("invalid_build", error_of(result).code, case[1])
		end
		support.remove(dir)
	end)

	it("says to fetch the submodule when PoB's sources are missing", function()
		local dir = support.temp_dir()
		assert(os.execute("ln -s " .. support.quote(support.exe) .. " " .. support.quote(dir .. "/pob-agent")) == 0)
		assert(os.execute("ln -s " .. support.quote(support.root .. "/agent") .. " " .. support.quote(dir .. "/agent")) == 0)

		local result = support.run({ "stats", support.fixture }, { cwd = dir, exe = dir .. "/pob-agent" })
		assert.are.equal(1, result.code)
		local error_output = error_of(result)
		assert.are.equal("pob_missing", error_output.code)
		assert.is_truthy(error_output.message:match("git submodule update %-%-init"), error_output.message)
		support.remove(dir)
	end)

	it("reports a PoB start failure without waiting for a key", function()
		local dir = support.temp_dir()
		assert(os.execute("ln -s " .. support.quote(support.exe) .. " " .. support.quote(dir .. "/pob-agent")) == 0)
		assert(os.execute("ln -s " .. support.quote(support.root .. "/agent") .. " " .. support.quote(dir .. "/agent")) == 0)
		assert(os.execute("mkdir -p " .. support.quote(dir .. "/pob/src") .. " "
			.. support.quote(dir .. "/pob/runtime/lua")) == 0)

		support.write(dir .. "/pob/src/_SimpleGraphic.def.lua", [[
function SetMainObject(object)
	__mainObject__ = object
end
function GetTime()
	return 0
end
]])
		support.write(dir .. "/pob/src/Launch.lua", [[
launch = {}
SetMainObject(launch)
main = {}
function launch:OnInit() end
]])
		support.write(dir .. "/pob/src/HeadlessWrapper.lua", [[
launch.promptMsg = "fake PoB failed"
print(launch.promptMsg)
io.read("*l")
]])

		local result = support.run({ "stats", support.fixture }, { cwd = dir, exe = dir .. "/pob-agent", timeout = "20" })
		assert.are.equal(1, result.code)
		local error_output = error_of(result)
		assert.are.equal("pob_start_failed", error_output.code)
		assert.is_truthy(error_output.message:match("fake PoB failed"), error_output.message)
		support.remove(dir)
	end)
end)
