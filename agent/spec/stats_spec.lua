local source = debug.getinfo(1, "S").source:sub(2)
local spec_dir = source:match("^(.*)/[^/]*$") or "."
package.path = spec_dir .. "/?.lua;" .. package.path
local support = require("support")

local function decode(text)
	return support.decode(text)
end

local function count_keys(value)
	local count = 0
	for _ in pairs(value) do
		count = count + 1
	end
	return count
end

local fixture_xml = support.read(support.fixture)
local expected = {}
for stat, value in fixture_xml:gmatch('<PlayerStat stat="([^"]*)" value="([^"]*)"') do
	expected[stat] = tonumber(value) or value
end

local cached
local function main_run()
	if not cached then
		local result = support.run({ "stats", support.fixture })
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
		assert.are.equal("Infernalist", output.build.ascendancy)
		assert.are.equal(78, output.build.level)
		assert.are.equal("Soulrend", output.build.mainSkill)
	end)

	it("prints the values the GUI saved in the fixture", function()
		local stats = main_run().output.stats
		assert.are.equal(1297, stats.Life)
		assert.are.equal(1936, stats.EnergyShield)
		assert.are.equal(5183.4790667235, stats.TotalEHP)
		assert.are.equal(5082.07400625, stats.TotalDPS)
		assert.are.equal(67, stats.FireResist)
		assert.are.equal(66, stats.ColdResist)
		assert.are.equal(37, stats.LightningResist)
		assert.are.equal(15, stats.ChaosResist)
	end)

	it("prints exactly the set of stats PoB saves for the build", function()
		local stats = main_run().output.stats
		assert.are.equal(117, count_keys(stats))
		for stat, value in pairs(expected) do
			assert.are.equal(value, stats[stat], stat)
		end
		for stat in pairs(stats) do
			assert.is_not_nil(expected[stat], "unexpected stat " .. stat)
		end
	end)

	it("does not round values for display", function()
		local stats = main_run().output.stats
		assert.are.equal(-121.43333333333, stats.LifeRegenRecovery)
		assert.are.equal(5183.4790667235, stats.TotalEHP)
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
		local dir = support.temp_dir()
		local path = dir .. "/stripped build.xml"
		support.write(path, fixture_xml:gsub("%s*<PlayerStat[^>]*/>", ""))

		local result = support.run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("stripped build", output.build.name)
		assert.are.equal(117, count_keys(output.stats))
		assert.are.equal(1297, output.stats.Life)
		support.remove(dir)
	end)

	it("adds fullDpsSkills only when PoB counts a skill in Full DPS", function()
		local dir = support.temp_dir()
		local path = dir .. "/full dps.xml"
		local changed, count = fixture_xml:gsub(
			'(<Skill [^>]-includeInFullDPS=")false("[^>]*>%s*<Gem[^>]-SkillGemEssenceDrain)',
			"%1true%2",
			1
		)
		assert.are.equal(1, count)
		support.write(path, changed)

		local result = support.run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.is_not_nil(output.fullDpsSkills)
		assert.are.equal(1, #output.fullDpsSkills)
		assert.are.equal("Essence Drain", output.fullDpsSkills[1].name)
		assert.are.equal(output.stats.FullDPS, output.fullDpsSkills[1].dps)
		support.remove(dir)
	end)

	it("works from another directory with a relative path containing spaces", function()
		local base = support.temp_dir()
		local dir = base .. "/with space"
		assert(os.execute("mkdir -p " .. support.quote(dir)) == 0)
		local name = "my build.xml"
		support.copy(support.fixture, dir .. "/" .. name)

		local relative = support.run({ "stats", name }, { cwd = dir })
		assert.are.equal(0, relative.code, relative.stdout .. relative.stderr)
		local output = decode(relative.stdout)
		assert.are.equal("my build", output.build.name)
		assert.are.equal(1297, output.stats.Life)

		local absolute = support.run({ "stats", dir .. "/" .. name })
		assert.are.equal(0, absolute.code, absolute.stdout .. absolute.stderr)
		assert.are.equal("my build", decode(absolute.stdout).build.name)
		support.remove(base)
	end)

	it("finds a build by name in the builds folder", function()
		local dir = support.temp_dir()
		support.copy(support.fixture, dir .. "/named build.xml")

		local found = support.run({ "stats", "named build" }, { env = { POB_AGENT_BUILDS_DIR = dir } })
		assert.are.equal(0, found.code, found.stdout .. found.stderr)
		assert.are.equal("named build", decode(found.stdout).build.name)

		local missing = support.run({ "stats", "no such build" }, { env = { POB_AGENT_BUILDS_DIR = dir } })
		assert.are.equal(1, missing.code)
		local error_output = decode(missing.stdout)
		assert.are.equal("build_not_found", error_output.error.code)
		assert.is_truthy(error_output.error.message:match("named build"))
		support.remove(dir)
	end)
end)
