-- Shared helpers for the process-level specs. A test runs the `pob-agent`
-- executable and looks only at standard output, standard error and the exit
-- code; it never reaches into the loader or PoB's objects.
local dkjson = require("dkjson")
local dir = require("pl.dir")
local file = require("pl.file")
local path = require("pl.path")
local utils = require("pl.utils")

local support = {}

local spec_dir = path.dirname(path.abspath(debug.getinfo(1, "S").source:sub(2)))
support.root = path.dirname(path.dirname(spec_dir))
support.exe = support.root .. "/pob-agent"
support.fixture = support.root .. "/agent/spec/fixtures/gui-build.xml"

support.quote = utils.quote_arg
support.mkdir = dir.makepath

-- Runs one command, such as ln or chmod, that must succeed.
function support.shell(...)
	assert(utils.execute(utils.quote_arg({ ... })))
end

function support.read(source)
	return assert(file.read(source))
end

function support.write(target, text)
	assert(file.write(target, text))
end

function support.copy(source_path, target_path)
	support.write(target_path, support.read(source_path))
end

support.fixture_xml = support.read(support.fixture)

-- The PlayerStat entries the GUI saved in the fixture, stat name to the saved
-- text. These are the expected values: they come from the GUI, not from us.
support.fixture_stats = {}
for stat, value in support.fixture_xml:gmatch('<PlayerStat stat="([^"]*)" value="([^"]*)"') do
	support.fixture_stats[stat] = value
end
support.fixture_stat_count = 0
for _ in pairs(support.fixture_stats) do
	support.fixture_stat_count = support.fixture_stat_count + 1
end

-- Replaces the first literal occurrence, failing when the text is not there.
function support.replace(text, old, new)
	local first, last = text:find(old, 1, true)
	assert(first, "not in the fixture: " .. old)
	return text:sub(1, first - 1) .. new .. text:sub(last + 1)
end

-- A copy of the fixture with one custom modifier in its configuration.
function support.with_custom_mod(mod)
	local changed, count = support.fixture_xml:gsub('<ConfigSet id="1" title="Default">', function()
		return '<ConfigSet id="1" title="Default"><Input name="customMods" string="' .. mod .. '"/>'
	end, 1)
	assert(count == 1, "no Default ConfigSet in the fixture")
	return changed
end

-- A copy of the fixture (or of the given text) with the given skills counted
-- in Full DPS.
function support.with_full_dps(gems, text)
	gems = gems or { "SkillGemEssenceDrain" }
	local changed = text or support.fixture_xml
	for _, gem in ipairs(gems) do
		local count
		changed, count = changed:gsub(
			'(<Skill [^>]-includeInFullDPS=")false("[^>]*>%s*<Gem[^>]-' .. gem .. ')',
			"%1true%2",
			1
		)
		assert(count == 1, "no " .. gem .. " skill in the fixture")
	end
	return changed
end

local zombie_skill = table.concat({
	'\t\t\t<Skill enabled="true" includeInFullDPS="false" label="" mainActiveSkill="1" '
		.. 'mainActiveSkillCalcs="1" set1="true" set2="true" set3="true">',
	'\t\t\t\t<Gem corruptLevel="0" corrupted="false" count="1" enableGlobal1="true" '
		.. 'enableGlobal2="true" enabled="true" '
		.. 'gemId="Metadata/Items/Gems/SkillGemRaiseZombie" level="20" '
		.. 'nameSpec="Raise Zombie" quality="0" skillId="RaiseZombiePlayer" '
		.. 'statSetIndex="nil" statSetIndexCalcs="nil" variantId="RaiseZombie"/>',
	'\t\t\t</Skill>',
	'',
}, "\n")

-- A copy of the fixture whose main skill raises a minion.
function support.with_minion()
	local changed, count = support.fixture_xml:gsub("\t\t</SkillSet>", function()
		return zombie_skill .. "\t\t</SkillSet>"
	end, 1)
	assert(count == 1, "no SkillSet in the fixture")
	changed, count = changed:gsub('mainSocketGroup="2"', 'mainSocketGroup="10"', 1)
	assert(count == 1, "no main socket group 2 in the fixture")
	return changed
end

-- A new temporary folder. Pass busted's `finally` to have it removed when
-- the test ends, whether it passes or fails.
function support.temp_dir(finally)
	local temp = path.tmpname()
	os.remove(temp)
	assert(dir.makepath(temp))
	if finally then
		finally(function()
			support.remove(temp)
		end)
	end
	return temp
end

-- Removes a temporary folder, including the parts a test made read-only.
function support.remove(folder)
	os.execute("chmod -R u+w " .. support.quote(folder) .. " 2>/dev/null; rm -rf " .. support.quote(folder))
end

-- A copy of the repository's layout in a folder: the pob-agent executable (copied,
-- since the executable finds its root by resolving symbolic links) and a link
-- to agent/. The test decides what pob/ holds.
function support.fake_root(folder)
	local exe = folder .. "/pob-agent"
	support.shell("cp", support.exe, exe)
	support.shell("ln", "-s", support.root .. "/agent", folder .. "/agent")
	return exe
end

-- Decodes one JSON document, rejecting anything after it.
function support.decode(text)
	local value, position, err = dkjson.decode(text, 1, nil)
	if err then
		error("invalid JSON: " .. tostring(err), 2)
	end
	if text:sub(position):match("%S") then
		error("trailing content after the JSON document", 2)
	end
	return value
end

-- Runs the executable and returns its exit code and both streams. Every run
-- has a timeout so a PoB prompt cannot hang the suite. With stdin_open, the
-- standard input is a pipe that never ends, so a read from it blocks.
function support.run(args, options)
	options = options or {}
	local command = { "cd", support.quote(options.cwd or support.root), "&&", "env" }
	for key, value in pairs(options.env or {}) do
		command[#command + 1] = support.quote(key .. "=" .. value)
	end
	command[#command + 1] = "timeout " .. (options.timeout or "60")
	command[#command + 1] = support.quote(options.exe or support.exe)
	for _, arg in ipairs(args) do
		command[#command + 1] = support.quote(arg)
	end
	local fifo
	if options.stdin_open then
		fifo = path.tmpname()
		os.remove(fifo)
		support.shell("mkfifo", fifo)
		-- Opened for reading and writing: the process itself keeps a writer.
		command[#command + 1] = "0<>" .. support.quote(fifo)
	end

	local _, code, stdout, stderr = utils.executeex(table.concat(command, " "))
	if fifo then
		os.remove(fifo)
	end
	return { code = code, stdout = stdout, stderr = stderr }
end

return support
