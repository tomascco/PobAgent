local support = require("support")
local lfs = require("lfs")

local fixture_xml = support.read(support.fixture)

local function mkdir(path)
	assert(support.mkdir(path))
	return path
end

local function stats(argument, builds, options)
	options = options or {}
	options.env = options.env or { POB_AGENT_BUILDS_DIR = builds }
	local result = support.run({ "stats", argument }, options)
	return support.decode(result.stdout), result
end

local function replace(text, old, new)
	local first, last = text:find(old, 1, true)
	assert(first, "not in the fixture: " .. old)
	return text:sub(1, first - 1) .. new .. text:sub(last + 1)
end

describe("pob-agent stats build lookup", function()
	local builds

	before_each(function()
		builds = mkdir(support.temp_dir() .. "/builds")
		support.copy(support.fixture, builds .. "/contagion infernalista.xml")
	end)

	after_each(function()
		support.remove((builds:gsub("/builds$", "")))
	end)

	local function assert_error(code, output, result)
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		assert.are.equal(code, output.error.code, output.error.message)
		assert.is_nil(output.stats)
		return output.error.message
	end

	local function assert_refused(code, text)
		local path = builds .. "/refused.xml"
		support.write(path, text)
		local message = assert_error(code, stats("refused", builds))
		assert.is_truthy(code == "build_load_failed" or message:find(path, 1, true), message)
		return message
	end

	it("finds a build by name, with spaces", function()
		local output, result = stats("contagion infernalista", builds)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal("contagion infernalista", output.build.name)
		assert.are.equal(1297, output.stats.Life)
	end)

	it("uses the portable's builds folder under HOME by default", function()
		local home = builds .. "/home"
		local default = mkdir(home .. "/Downloads/PathOfBuildingCommunity-PoE2-Portable (2)/Builds")
		support.copy(support.fixture, default .. "/mine.xml")
		local output, result = stats("mine", nil, { env = { HOME = home, POB_AGENT_BUILDS_DIR = "" } })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal("mine", output.build.name)
	end)

	it("takes an argument with a slash or ending in .xml as a path", function()
		for _, argument in ipairs({ "contagion infernalista.xml", "./contagion infernalista.xml" }) do
			local output, result = stats(argument, builds .. "/missing", { cwd = builds })
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
			assert.are.equal("contagion infernalista", output.build.name)
		end
		assert_error("file_not_found", stats("./contagion infernalista", builds, { cwd = builds }))
	end)

	it("lists the builds when the name is unknown", function()
		support.copy(support.fixture, builds .. "/another.xml")
		support.write(builds .. "/notes.txt", "")
		mkdir(builds .. "/folder.xml")
		local message = assert_error("build_not_found", stats("unknown", builds))
		assert.is_truthy(message:find("builds: another, contagion infernalista$"), message)
	end)

	it("lists the builds when the name is that of a folder", function()
		mkdir(builds .. "/folder.xml")
		local message = assert_error("build_not_found", stats("folder", builds))
		assert.is_truthy(message:find("builds: contagion infernalista$"), message)
	end)

	it("never opens a Settings.xml, even one that is a valid build", function()
		support.copy(support.fixture, builds .. "/Settings.xml")
		support.copy(support.fixture, builds .. "/settings.xml")
		for _, argument in ipairs({ "Settings", builds .. "/Settings.xml", builds .. "/settings.xml" }) do
			local message = assert_error("file_unreadable", stats(argument, builds))
			assert.is_truthy(message:find("login token", 1, true), message)
		end
	end)

	it("reads a build whose name only ends in Settings", function()
		support.copy(support.fixture, builds .. "/MySettings.xml")
		local _, result = stats("MySettings", builds)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
	end)

	it("names the builds folder and its variable when the folder does not exist", function()
		local missing = builds .. "/missing"
		local message = assert_error("builds_dir_unavailable", stats("unknown", missing))
		assert.is_truthy(message:find(missing, 1, true), message)
		assert.is_truthy(message:find("POB_AGENT_BUILDS_DIR", 1, true), message)
	end)

	it("refuses what is not a PoE2 build", function()
		assert_refused("empty_build", "")
		assert_refused("invalid_xml", "this is not xml\n")
		assert_refused("invalid_xml", fixture_xml:sub(1, math.floor(#fixture_xml / 2)))
		assert_refused("not_a_poe2_build", (fixture_xml:gsub("PathOfBuilding2>", "PathOfBuilding>")))
		assert_refused("not_a_poe2_build", "<PathOfBuilding2></PathOfBuilding2>")
	end)

	it("refuses a build PoB fails to load", function()
		local broken = replace(fixture_xml, "<Sockets/>", '<Sockets><Socket itemId="1"/></Sockets>')
		assert_refused("build_load_failed", broken)
	end)

	it("reads a build that starts with a UTF-8 byte order mark", function()
		support.write(builds .. "/bom.xml", "\239\187\191" .. fixture_xml)
		local output, result = stats("bom", builds)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(1297, output.stats.Life)
	end)

	it("leaves the builds folder unchanged", function()
		local path = builds .. "/contagion infernalista.xml"
		assert(lfs.touch(path, 1000000000))
		local _, result = stats("contagion infernalista", builds)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(1000000000, lfs.attributes(path, "modification"))
		assert.are.equal(fixture_xml, support.read(path))
		local entries = {}
		for entry in lfs.dir(builds) do
			entries[#entries + 1] = entry
		end
		table.sort(entries)
		assert.are.same({ ".", "..", "contagion infernalista.xml" }, entries)
	end)
end)
