local support = require("support")

local function manifest(version)
	return '<?xml version="1.0" encoding="UTF-8"?>\n<PoBVersion>\n\t<Version number="' .. version
		.. '" platform="win32" branch="master"/>\n\t<File name="Version" part="default"/>\n</PoBVersion>\n'
end

-- A copy of the tool whose PoB has the version, or no manifest.xml without one.
local function tool_with(version)
	local root = support.temp_dir(support.on_cleanup)
	local exe = support.fake_root(root)
	support.mkdir(root .. "/pob")
	for _, name in ipairs({ "src", "runtime" }) do
		support.shell("ln", "-s", support.root .. "/pob/" .. name, root .. "/pob/" .. name)
	end
	if version then
		support.write(root .. "/pob/manifest.xml", manifest(version))
	end
	return exe
end

-- The folder of a portable with the build "mine", and the text in its manifest.xml, if any.
local function portable_with(text)
	local folder = support.temp_dir(support.on_cleanup) .. "/PoB Portable (2)"
	support.mkdir(folder .. "/Builds")
	support.copy(support.fixture, folder .. "/Builds/mine.xml")
	if text then
		support.write(folder .. "/manifest.xml", text)
	end
	return folder
end

-- The output of `stats` that ended well.
local function output_of(result)
	assert.are.equal(0, result.code, result.stdout .. result.stderr)
	return support.decode(result.stdout)
end

describe("the version of PoB in pob-agent stats", function()
	after_each(support.clean_up)

	it("warns when the PoB that owns the builds folder has another one", function()
		local exe = tool_with("0.28.1")
		local folder = portable_with(manifest("0.29.0"))
		local results = support.run_all({
			{ { "stats", "mine" }, { exe = exe, env = { POB_AGENT_BUILDS_DIR = folder .. "/Builds" } } },
			{ { "stats", folder .. "/Builds/mine.xml" }, { exe = exe } },
			{ { "stats", "mine.xml" }, { exe = exe, cwd = folder .. "/Builds" } },
		})
		for _, result in ipairs(results) do
			local output = output_of(result)
			assert.are.same({ tool = "0.28.1", portable = "0.29.0" }, output.pobVersion)
			assert.are.equal(1, #output.warnings)
			assert.is_truthy(output.warnings[1]:find("0.28.1", 1, true), output.warnings[1])
			assert.is_truthy(output.warnings[1]:find("0.29.0", 1, true), output.warnings[1])
		end
	end)

	it("gives no warning when both are the same", function()
		local folder = portable_with(manifest("0.28.1"))
		local output = output_of(support.run({ "stats", folder .. "/Builds/mine.xml" }, { exe = tool_with("0.28.1") }))
		assert.are.same({ tool = "0.28.1", portable = "0.28.1" }, output.pobVersion)
		assert.is_nil(output.warnings)
	end)

	it("gives no warning when that of the tool is not known", function()
		local folder = portable_with(manifest("0.29.0"))
		local output = output_of(support.run({ "stats", folder .. "/Builds/mine.xml" }, { exe = tool_with(nil) }))
		assert.are.same({ tool = "?", portable = "0.29.0" }, output.pobVersion)
		assert.is_nil(output.warnings)
	end)

	it("has only that of the tool when the manifest is not there or does not tell it", function()
		local function assert_no_portable(folder, case)
			local output = output_of(support.run({ "stats", folder .. "/Builds/mine.xml" }))
			assert.are.equal("string", type(output.pobVersion.tool), case)
			assert.is_nil(output.pobVersion.portable, case)
			assert.is_nil(output.warnings, case)
		end
		assert_no_portable(portable_with(nil), "no file")
		for _, text in ipairs({
			"",
			"not xml",
			manifest("0.29.0"):sub(1, -5),
			"</PoBVersion>",
			"<PoBVersion/>",
			"<PoBVersion>text</PoBVersion>",
			'<PoBVersion><Version branch="master"/></PoBVersion>',
			manifest(""),
			'<Other><Version number="0.29.0"/></Other>',
		}) do
			assert_no_portable(portable_with(text), text)
		end

		local is_folder = portable_with(nil)
		support.mkdir(is_folder .. "/manifest.xml")
		assert_no_portable(is_folder, "a folder")
		local unreadable = portable_with(manifest("0.29.0"))
		support.shell("chmod", "000", unreadable .. "/manifest.xml")
		assert_no_portable(unreadable, "unreadable")
	end)

	it("opens only the manifest in the folder of the portable, never its Settings.xml", function()
		local folder = portable_with(manifest("0.29.0"))
		support.write(folder .. "/Settings.xml", manifest("9.9.9"))
		support.write(folder .. "/Launch.lua", "error('loaded from the portable')\n")
		local log = support.temp_dir(support.on_cleanup) .. "/opened"
		-- It runs before the tool, which then opens every file through it.
		local record_opens = ([[
			local open = io.open
			io.open = function(path, ...)
				local log = open(%q, "a")
				log:write(path, "\n")
				log:close()
				return open(path, ...)
			end
		]]):format(log)
		local result = support.run({ "stats", folder .. "/Builds/mine.xml" },
			{ cold = true, env = { LUA_INIT = record_opens } })
		assert.are.equal("0.29.0", output_of(result).pobVersion.portable)
		support.assert_hidden({ "9.9.9" }, result, {})

		local opened = {}
		for path in support.read(log):gmatch("[^\n]+") do
			if path:find(folder, 1, true) then
				opened[#opened + 1] = path:sub(#folder + 2)
			end
		end
		table.sort(opened)
		assert.are.same({ "Builds/mine.xml", "manifest.xml" }, opened)
	end)

	it("does not count in --check", function()
		local folder = portable_with(manifest("0.29.0"))
		local other = folder .. "/Builds/other.xml"
		support.write(other, support.replace(support.fixture_xml, 'stat="Life" value="2523"', 'stat="Life" value="1"'))
		local exe = tool_with("0.28.1")
		local results = support.run_all({
			{ { "stats", folder .. "/Builds/mine.xml", "--check" }, { exe = exe } },
			{ { "stats", other, "--check" }, { exe = exe } },
		})
		local same = output_of(results[1])
		assert.are.equal(1, #same.warnings)
		assert.are.same({ compared = support.fixture_stat_count, mismatches = {} }, same.check)

		assert.are.equal(3, results[2].code, results[2].stdout .. results[2].stderr)
		assert.are.same({ { kind = "player", stat = "Life", gui = 1, ours = 2523 } },
			support.decode(results[2].stdout).check.mismatches)
	end)
end)
