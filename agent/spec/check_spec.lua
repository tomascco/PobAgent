local support = require("support")
local decode = support.decode

-- The saved stats are the expected values of the check: they come from the GUI,
-- not from our own run. Variations are made from the fixture in a temporary
-- folder, never from the fixture itself.
local fixture_xml = support.read(support.fixture)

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
		support.write(path, support.replace(fixture_xml, '<PlayerStat stat="AverageHit"',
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
		assert.are.equal(117, output.check.compared)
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
		local immortal = support.with_custom_mod("100% reduced Damage taken")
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

	it("counts distinct stats, not duplicate saved tags", function()
		local dir = support.temp_dir(finally)
		local path = dir .. "/duplicate.xml"
		support.write(path, support.replace(fixture_xml, '<PlayerStat stat="AverageHit"',
			'<PlayerStat stat="Life" value="1297"/>\r\n\t\t<PlayerStat stat="AverageHit"'))

		local result, output = check(path)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert.are.equal(117, output.check.compared)
		assert.are.same({}, output.check.mismatches)
	end)

	it("matches FullDPSSkill entries by skill name, not by position", function()
		local dir = support.temp_dir(finally)
		local source = dir .. "/full dps.xml"
		support.write(source, support.with_full_dps())

		local computed_result = support.run({ "stats", source })
		assert.are.equal(0, computed_result.code, computed_result.stdout .. computed_result.stderr)
		local computed = decode(computed_result.stdout)
		assert.are.equal(1, #computed.fullDpsSkills)
		assert.are.equal("Essence Drain", computed.fullDpsSkills[1].name)
		local dps = computed.fullDpsSkills[1].dps

		-- Same DPS under another name: pairing by position would call it a match.
		local renamed = support.replace(support.with_full_dps(), "\t</Build>", table.concat({
			string.format('\t\t<FullDPSSkill stat="Another Skill" value="%s" skillPart="" source=""/>',
				tostring(dps)),
			"\t</Build>",
		}, "\r\n"))
		local path = dir .. "/renamed.xml"
		support.write(path, renamed)

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		local saved_mismatch = mismatch_named(output.check.mismatches, "Another Skill")
		assert.are.equal("fullDps", saved_mismatch.kind)
		assert.are.equal(dps, saved_mismatch.gui)
		assert.is_nil(saved_mismatch.ours)
		local our_mismatch = mismatch_named(output.check.mismatches, "Essence Drain")
		assert.are.equal("fullDps", our_mismatch.kind)
		assert.is_nil(our_mismatch.gui)
		assert.are.equal(dps, our_mismatch.ours)
	end)

	it("does not mispair FullDPSSkill entries when the list is shifted", function()
		local dir = support.temp_dir(finally)
		local gems = { "SkillGemEssenceDrain", "SkillGemContagion" }
		local source = dir .. "/two skills.xml"
		support.write(source, support.with_full_dps(gems))

		local computed_result = support.run({ "stats", source })
		assert.are.equal(0, computed_result.code, computed_result.stdout .. computed_result.stderr)
		local computed = decode(computed_result.stdout)
		assert.are.equal(2, #computed.fullDpsSkills)
		assert.are_not.equal(computed.fullDpsSkills[1].name, computed.fullDpsSkills[2].name)
		assert.are_not.equal(computed.fullDpsSkills[1].dps, computed.fullDpsSkills[2].dps)

		-- Keep the values in order but swap the names: pairing by position would
		-- call every value a match.
		local entries = {}
		for index, entry in ipairs(computed.fullDpsSkills) do
			local name = computed.fullDpsSkills[#computed.fullDpsSkills - index + 1].name
			entries[#entries + 1] = string.format(
				'\t\t<FullDPSSkill stat="%s" value="%s" skillPart="" source=""/>',
				name,
				tostring(entry.dps)
			)
		end
		entries[#entries + 1] = "\t</Build>"
		local path = dir .. "/shifted.xml"
		support.write(path, support.replace(support.with_full_dps(gems), "\t</Build>",
			table.concat(entries, "\r\n")))

		local result, output = check(path)
		assert.are.equal(3, result.code, result.stdout .. result.stderr)
		for _, entry in ipairs(computed.fullDpsSkills) do
			local mismatch = mismatch_named(output.check.mismatches, entry.name)
			assert.are.equal("fullDps", mismatch.kind)
			assert.is_not_nil(mismatch.gui)
			assert.is_not_nil(mismatch.ours)
		end
	end)

	it("reports malformed saved stats as a JSON error", function()
		local dir = support.temp_dir(finally)
		local cases = {
			{ "missing stat", '<PlayerStat value="1"/>' },
			{ "missing value", '<MinionStat stat="Life"/>' },
			{ "missing full dps stat", '<FullDPSSkill value="1"/>' },
		}
		for _, case in ipairs(cases) do
			local path = dir .. "/" .. case[1] .. ".xml"
			support.write(path, support.replace(fixture_xml, '<PlayerStat stat="AverageHit"',
				case[2] .. '\r\n\t\t<PlayerStat stat="AverageHit"'))

			local result = support.run({ "stats", path, "--check" })
			assert.are.equal(1, result.code, result.stdout .. result.stderr)
			local output = decode(result.stdout)
			assert.are.equal("invalid_saved_stats", output.error.code)
			assert.is_truthy(output.error.message:match("stat"), output.error.message)
			assert.is_nil(result.stderr:match("stack traceback"), result.stderr)
		end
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
