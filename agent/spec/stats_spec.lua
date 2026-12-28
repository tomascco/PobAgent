local support = require("support")
local tablex = require("pl.tablex")
local decode = support.decode

-- These tests are about the executable itself.
local function run(args, options)
	return support.run(args, tablex.merge(options or {}, { cold = true }, true))
end

-- The GUI saves each stat as Lua's tostring of the value (14 significant
-- digits); the tool prints full precision, so a value matches the saved one
-- when it gives the same text.
local fixture_xml = support.fixture_xml
local saved = support.fixture_stats

local cached
local function main_run()
	if not cached then
		local result = run({ "stats", support.fixture })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		cached = { result = result, output = decode(result.stdout) }
	end
	return cached
end

describe("pob-agent stats", function()
	it("prints the build identity", function()
		local output = main_run().output
		assert.are.equal("gui-build", output.build.name)
		assert.are.equal("Witch", output.build.class)
		assert.are.equal("Blood Mage", output.build.ascendancy)
		assert.are.equal(87, output.build.level)
		assert.are.equal("Dark Consequences", output.build.mainSkill)
	end)

	it("prints the values the GUI saved in the fixture", function()
		local stats = main_run().output.stats
		assert.are.equal(2523, stats.Life)
		assert.are.equal(2213, stats.Mana)
		assert.are.equal("15449.721103031", tostring(stats.TotalEHP))
		assert.are.equal("272197.408959", tostring(stats.TotalDPS))
		assert.are.equal(78, stats.FireResist)
		assert.are.equal(77, stats.ColdResist)
		assert.are.equal(76, stats.LightningResist)
		assert.are.equal(15, stats.ChaosResist)
	end)

	it("prints exactly the set of stats PoB saves for the build", function()
		local stats = main_run().output.stats
		assert.are.equal(support.fixture_stat_count, tablex.size(stats))
		for stat, value in pairs(saved) do
			assert.are.equal(value, tostring(stats[stat]), stat)
		end
		for stat in pairs(stats) do
			assert.is_not_nil(saved[stat], "unexpected stat " .. stat)
		end
	end)

	it("does not round values to the 14 digits the GUI saves", function()
		local stats = main_run().output.stats
		assert.are_not.equal(tonumber(saved.SpiritUnreservedPercent), stats.SpiritUnreservedPercent)
		assert.are.equal(saved.SpiritUnreservedPercent, tostring(stats.SpiritUnreservedPercent))
		assert.are_not.equal(tonumber(saved.TotalEHP), stats.TotalEHP)
		assert.are.equal(saved.TotalEHP, tostring(stats.TotalEHP))
	end)

	it("has no minion or full DPS sections when PoB has none", function()
		local output = main_run().output
		assert.is_nil(output.minionStats)
		assert.is_nil(output.fullDpsSkills)
	end)

	it("writes only the JSON document to stdout and PoB's log to stderr", function()
		local result = main_run().result
		assert.is_truthy(result.stdout:match("^%s*{"))
		assert.is_truthy(result.stdout:match("}%s*$"))
		assert.is_truthy(result.stderr:match("Loading main script"))
	end)

	it("computes the stats itself instead of copying the saved ones", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/stripped build.xml"
		support.write(path, fixture_xml:gsub("%s*<PlayerStat[^>]*/>", ""))

		local result = run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("stripped build", output.build.name)
		assert.are.equal(support.fixture_stat_count, tablex.size(output.stats))
		assert.are.equal(2523, output.stats.Life)
	end)

	it("adds fullDpsSkills only when PoB counts a skill in Full DPS", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/full dps.xml"
		support.write(path, support.with_full_dps())

		local result = run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.is_not_nil(output.fullDpsSkills)
		assert.are.equal(1, #output.fullDpsSkills)
		assert.are.equal("Essence Drain", output.fullDpsSkills[1].name)
		assert.are.equal(output.stats.FullDPS, output.fullDpsSkills[1].dps)
	end)

	it("adds minionStats only when the main skill has a minion", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/minion.xml"
		support.write(path, support.with_minion())

		local result = run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("Raise Zombie", output.build.mainSkill)
		assert.is_not_nil(output.minionStats)
		assert.are.equal("number", type(output.minionStats.Life))
		assert.is_true(output.minionStats.Life > 0)
	end)

	it("writes infinite stats as the string inf", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/immortal.xml"
		support.write(path, support.with_custom_mod("100% reduced Damage taken"))

		local result = run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("inf", output.stats.TotalEHP)
		assert.are.equal("inf", output.stats.PhysicalMaximumHitTaken)
	end)

	it("works when PoB's source folder is a symbolic link outside the repository", function()
		local dir = support.temp_dir(finally) .. "/linked"
		assert(support.mkdir(dir .. "/pob/runtime"))
		local exe = support.fake_root(dir)
		support.shell("ln", "-s", support.root .. "/pob/src", dir .. "/pob/src")
		support.shell("ln", "-s", support.root .. "/pob/runtime/lua", dir .. "/pob/runtime/lua")

		local result = run({ "stats", support.fixture }, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(2523, decode(result.stdout).stats.Life)
	end)

	it("does not load Lua modules from the folder it runs in", function()
		local dir = support.temp_dir(finally)
		support.write(dir .. "/dkjson.lua", "error('loaded from the current folder')\n")
		support.write(dir .. "/lfs.lua", "error('loaded from the current folder')\n")

		local result = run({ "stats", support.fixture }, { cwd = dir })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
	end)

	it("works through a symbolic link on the PATH", function()
		local bin = support.temp_dir(finally)
		support.shell("ln", "-s", support.exe, bin .. "/pob-agent")

		local result = run({ "stats", support.fixture }, {
			cwd = bin,
			exe = "pob-agent",
			env = { PATH = bin .. ":" .. os.getenv("PATH") },
		})
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(2523, decode(result.stdout).stats.Life)
	end)

	it("does not read a Settings.xml where PoB looks for one, nor write in PoB's folder", function()
		local dir = support.temp_dir(finally) .. "/settings"
		local src = dir .. "/pob/src"
		assert(support.mkdir(src))
		assert(support.mkdir(dir .. "/pob/runtime"))
		local exe = support.fake_root(dir)
		support.shell("ln", "-s", support.root .. "/pob/runtime/lua", dir .. "/pob/runtime/lua")
		support.shell("cp", "-as", support.root .. "/pob/src/.", src .. "/")

		-- Headless, PoB's host stubs give an empty script path, so PoB would
		-- look for its settings at /Settings.xml. Make them answer like the
		-- GUI's host does in the portable: scripts, runtime and Settings.xml in
		-- one folder. (The copy is a link to the real file: replace, not write.)
		local host = src .. "/_SimpleGraphic.def.lua"
		local host_text = support.read(host)
		local count
		host_text, count = host_text:gsub("(function Get%a+Path%(%)%s*return )\"\"", "%1" .. string.format("%q", src))
		assert.are.equal(3, count)
		assert(os.remove(host))
		support.write(host, host_text)

		-- Read, this Settings.xml would stop PoB with "'PathOfBuilding2' root
		-- element missing".
		support.write(src .. "/Settings.xml", "<Wrong/>")
		support.shell("chmod", "-R", "a-w", dir .. "/pob")

		local result = run({ "stats", support.fixture }, { cwd = dir, exe = exe })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(2523, decode(result.stdout).stats.Life)
		assert.is_nil(result.stderr:match("Settings%.xml"))
	end)

	it("works from another directory with a relative path containing spaces", function()
		local base = support.temp_dir(finally)
		local dir = base .. "/with space"
		assert(support.mkdir(dir))
		local name = "my build.xml"
		support.copy(support.fixture, dir .. "/" .. name)

		local relative = run({ "stats", name }, { cwd = dir })
		assert.are.equal(0, relative.code, relative.stdout .. relative.stderr)
		local output = decode(relative.stdout)
		assert.are.equal("my build", output.build.name)
		assert.are.equal(2523, output.stats.Life)

		local absolute = run({ "stats", dir .. "/" .. name })
		assert.are.equal(0, absolute.code, absolute.stdout .. absolute.stderr)
		assert.are.equal("my build", decode(absolute.stdout).build.name)
	end)
end)
