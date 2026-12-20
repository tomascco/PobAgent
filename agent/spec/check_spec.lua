local support = require("support")
local decode = support.decode

-- The saved stats are the expected values of the check: they come from the GUI,
-- not from our own run. Variations are made from the fixture in a temporary
-- folder, never from the fixture itself.
local fixture_xml = support.read(support.fixture)

local function replace(text, old, new)
	local first, last = text:find(old, 1, true)
	assert(first, "not in the fixture: " .. old)
	return text:sub(1, first - 1) .. new .. text:sub(last + 1)
end

local function set_stat(text, stat, value)
	local changed, count = text:gsub(
		'(<PlayerStat stat="' .. stat .. '" value=")[^"]*(")',
		function(prefix, suffix)
			return prefix .. value .. suffix
		end,
		1
	)
	assert.are.equal(1, count, "not in the fixture: " .. stat)
	return changed
end

local function mismatch_named(mismatches, stat)
	for _, mismatch in ipairs(mismatches) do
		if mismatch.stat == stat then
			return mismatch
		end
	end
	error("no mismatch for " .. stat, 2)
end

local function check(path)
	local result = support.run({ "stats", path, "--check" })
	return result, decode(result.stdout)
end

local function with_custom_mod(mod)
	local changed, count = fixture_xml:gsub('<ConfigSet id="1" title="Default">', function()
		return '<ConfigSet id="1" title="Default"><Input name="customMods" string="' .. mod .. '"/>'
	end, 1)
	assert.are.equal(1, count)
	return changed
end

describe("pob-agent stats --check", function()
	it("passes on the fixture, comparing every stat the GUI saved", function()
		local result = support.run({ "stats", support.fixture, "--check" })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal(117, output.check.compared)
		assert.are.same({}, output.check.mismatches)

		-- A pass still prints the rest of the output.
		assert.are.equal("gui-build", output.build.name)
		assert.are.equal(1297, output.stats.Life)
	end)

	it("takes --check before the build too", function()
		local result = support.run({ "stats", "--check", support.fixture })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(117, decode(result.stdout).check.compared)
	end)

	it("exits 3 and lists a saved stat that differs, with both values", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/changed.xml"
		support.write(path, set_stat(fixture_xml, "Life", "1298"))

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		assert.are.equal(117, output.check.compared)
		assert.are.equal(1, #output.check.mismatches)
		local mismatch = output.check.mismatches[1]
		assert.are.equal("player", mismatch.kind)
		assert.are.equal("Life", mismatch.stat)
		assert.are.equal(1298, mismatch.gui)
		assert.are.equal(1297, mismatch.ours)

		-- The rest of the output is still printed.
		assert.are.equal("changed", output.build.name)
		assert.are.equal(1297, output.stats.Life)
	end)

	it("reports a saved stat that our result does not have", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/extra.xml"
		support.write(path, replace(fixture_xml, '<PlayerStat stat="AverageHit"',
			'<PlayerStat stat="MadeUp" value="1"/>\r\n\t\t<PlayerStat stat="AverageHit"'))

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		assert.are.equal(118, output.check.compared)
		local mismatch = mismatch_named(output.check.mismatches, "MadeUp")
		assert.are.equal("player", mismatch.kind)
		assert.are.equal(1, mismatch.gui)
		assert.is_nil(mismatch.ours)
	end)

	it("reports a computed stat that the file does not have", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/missing.xml"
		local stripped, count = fixture_xml:gsub('%s*<PlayerStat stat="Life"[^>]*/>', "", 1)
		assert.are.equal(1, count)
		support.write(path, stripped)

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		assert.are.equal(116, output.check.compared)
		local mismatch = mismatch_named(output.check.mismatches, "Life")
		assert.is_nil(mismatch.gui)
		assert.are.equal(1297, mismatch.ours)
	end)

	it("accepts a relative difference of at most 1e-6 and refuses more", function()
		local dir = support.temp_dir(finally)

		local within = dir .. "/within.xml"
		support.write(within, set_stat(fixture_xml, "Life", "1297.001"))
		local result, output = check(within)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.same({}, output.check.mismatches)

		local beyond = dir .. "/beyond.xml"
		support.write(beyond, set_stat(fixture_xml, "Life", "1297.01"))
		result, output = check(beyond)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		assert.are.equal(1297.01, mismatch_named(output.check.mismatches, "Life").gui)
	end)

	it("matches infinities with the same sign and refuses the other sign", function()
		local dir = support.temp_dir(finally)
		local immortal = with_custom_mod("100% reduced Damage taken")
		local source = dir .. "/immortal.xml"
		support.write(source, immortal)

		local computed_result = support.run({ "stats", source })
		assert.are.equal(0, computed_result.code, computed_result.stdout .. computed_result.stderr)
		local computed = decode(computed_result.stdout)
		assert.are.equal("inf", computed.stats.TotalEHP)

		-- Write our values as the saved ones: the only thing left for the check
		-- to disagree about is how it compares infinity.
		local saved = immortal:gsub('(<PlayerStat stat="[^"]*" value=")[^"]*(")', function(prefix, suffix)
			local stat = prefix:match('stat="([^"]*)"')
			local value = computed.stats[stat]
			if value == "inf" or value == "-inf" or value == "nan" then
				return prefix .. value .. suffix
			end
			return prefix .. tostring(value) .. suffix
		end)
		local same = dir .. "/same.xml"
		support.write(same, saved)
		local result = support.run({ "stats", same, "--check" })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)

		local flipped = dir .. "/flipped.xml"
		support.write(flipped, set_stat(saved, "TotalEHP", "-inf"))
		result = check(flipped)
		local output = decode(result.stdout)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		local mismatch = mismatch_named(output.check.mismatches, "TotalEHP")
		assert.are.equal("-inf", mismatch.gui)
		assert.are.equal("inf", mismatch.ours)
	end)

	it("compares MinionStat and FullDPSSkill entries", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/more stats.xml"
		local changed, count = fixture_xml:gsub("\t</Build>", table.concat({
			'\t\t<MinionStat stat="Life" value="123"/>',
			'\t\t<FullDPSSkill stat="Extra" value="7" skillPart="" source=""/>',
			"\t</Build>",
		}, "\r\n"), 1)
		assert.are.equal(1, count)
		support.write(path, changed)

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		assert.are.equal(119, output.check.compared)

		local minion = mismatch_named(output.check.mismatches, "Life")
		assert.are.equal("minion", minion.kind)
		assert.are.equal(123, minion.gui)
		assert.is_nil(minion.ours)

		local full_dps = mismatch_named(output.check.mismatches, "Extra")
		assert.are.equal("fullDps", full_dps.kind)
		assert.are.equal(7, full_dps.gui)
		assert.is_nil(full_dps.ours)
	end)

	it("refuses to check a file with no saved stats", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/unsaved.xml"
		local stripped = fixture_xml:gsub("%s*<PlayerStat[^>]*/>", "")
		support.write(path, stripped)

		local result = support.run({ "stats", path, "--check" })
		assert.are.equal(1, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("no_saved_stats", output.error.code)
		assert.is_truthy(output.error.message:match("save the build in the GUI first"), output.error.message)
	end)

	it("does not read the saved stats without --check", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/unreadable stats.xml"
		support.write(path, set_stat(fixture_xml, "Life", "not a number"))

		local result = support.run({ "stats", path })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.is_nil(output.check)
		assert.are.equal(1297, output.stats.Life)
	end)
end)
