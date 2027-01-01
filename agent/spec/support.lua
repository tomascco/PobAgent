-- Shared helpers for the process-level specs. A test runs the tool and looks only
-- at standard output, standard error and the exit code; it never reaches into the
-- loader or PoB's objects.
local dkjson = require("dkjson")
local luassert = require("luassert")
local dir = require("pl.dir")
local file = require("pl.file")
local path = require("pl.path")
local tablex = require("pl.tablex")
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

-- What to undo after each test. busted runs only the last `finally` of a test, and some
-- make several folders. A spec that uses it needs `after_each(support.clean_up)`.
local cleanups = {}
function support.on_cleanup(cleanup)
	cleanups[#cleanups + 1] = cleanup
end

function support.clean_up()
	for _, cleanup in ipairs(cleanups) do
		cleanup()
	end
	cleanups = {}
end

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
	local changed, count = support.fixture_xml:gsub('<ConfigSet id="1">', function()
		return '<ConfigSet id="1"><Input name="customMods" string="' .. mod .. '"/>'
	end, 1)
	assert(count == 1, "no ConfigSet 1 in the fixture")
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
			'(<Skill [^>]-includeInFullDPS=")nil("[^>]*>%s*<Gem[^>]-' .. gem .. ')',
			"%1true%2",
			1
		)
		assert(count == 1, "no " .. gem .. " skill in the fixture")
	end
	return changed
end

-- A copy of the fixture whose main skill is the given gem, by the end of its id in PoB, its
-- name and the id of its skill.
local function with_main_skill(gem, name, skill)
	local changed, count = support.fixture_xml:gsub("\t\t</SkillSet>", function()
		return table.concat({
			'\t\t\t<Skill enabled="true" includeInFullDPS="false" label="" mainActiveSkill="1" '
				.. 'mainActiveSkillCalcs="1" set1="true" set2="true" set3="true">',
			'\t\t\t\t<Gem corruptLevel="0" corrupted="false" count="1" enableGlobal1="true" '
				.. 'enableGlobal2="true" enabled="true" '
				.. 'gemId="Metadata/Items/Gems/SkillGem' .. gem .. '" level="20" '
				.. 'nameSpec="' .. name .. '" quality="0" skillId="' .. skill .. '" '
				.. 'statSetIndex="nil" statSetIndexCalcs="nil" variantId="' .. gem .. '"/>',
			'\t\t\t</Skill>',
			'\t\t</SkillSet>',
		}, "\n")
	end, 1)
	assert(count == 1, "no SkillSet in the fixture")
	changed, count = changed:gsub('mainSocketGroup="4"', 'mainSocketGroup="11"', 1)
	assert(count == 1, "no main socket group 4 in the fixture")
	return changed
end

-- A copy of the fixture whose main skill raises a minion.
function support.with_minion()
	return with_main_skill("RaiseZombie", "Raise Zombie", "RaiseZombiePlayer")
end

-- A copy of the fixture whose main skill is an attack with a mace. It has no mace.
function support.with_mace_skill()
	return with_main_skill("PerfectStrike", "Perfect Strike", "PerfectStrikePlayer")
end

-- A copy of the build with one more item, that no slot has yet.
function support.with_new_item(text, id, item)
	local escaped = item:gsub("&", "&amp;"):gsub("<", "&lt;")
	return support.replace(text, '<Item id="1">',
		'<Item id="' .. id .. '">\n' .. escaped .. '\n</Item>\n<Item id="1">')
end

-- A copy of the fixture (or of the given text) with the item in the slot. A second item needs
-- an `id` of its own.
function support.with_item(slot, item, text, id)
	local changed = support.with_new_item(text or support.fixture_xml, id or 99, item)
	local count
	changed, count = changed:gsub('itemId="%d+"( itemPbURL="" name="' .. slot .. '")',
		'itemId="' .. (id or 99) .. '"%1')
	assert(count == 1, "no slot " .. slot .. " in the fixture")
	return changed
end

-- A copy of the fixture with the jewel in the socket, by its number.
function support.with_jewel(socket, item)
	return support.replace(support.with_new_item(support.fixture_xml, 98, item), "<Sockets/>",
		'<Sockets><Socket nodeId="' .. socket .. '" itemId="98"/></Sockets>')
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

-- The path of a new build file with the text, removed by support.clean_up.
function support.build_file(text)
	local target = support.temp_dir(support.on_cleanup) .. "/build.xml"
	support.write(target, text)
	return target
end

-- The path of a new file with the request, a table or its JSON text, removed by support.clean_up.
function support.request_file(fields)
	local target = support.temp_dir(support.on_cleanup) .. "/request.json"
	support.write(target, type(fields) == "string" and fields or dkjson.encode(fields))
	return target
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

-- The text of the manifest.xml of a PoB with the version.
function support.manifest(version)
	return '<?xml version="1.0" encoding="UTF-8"?>\n<PoBVersion>\n\t<Version number="' .. version
		.. '" platform="win32" branch="master"/>\n\t<File name="Version" part="default"/>\n</PoBVersion>\n'
end

-- The executable on a PoB with the version, or with no manifest.xml when it is nil. A spec that
-- uses it needs `after_each(support.clean_up)`.
function support.tool_with_version(version)
	local root = support.temp_dir(support.on_cleanup)
	local exe = support.fake_root(root)
	support.mkdir(root .. "/pob")
	for _, name in ipairs({ "src", "runtime" }) do
		support.shell("ln", "-s", support.root .. "/pob/" .. name, root .. "/pob/" .. name)
	end
	if version then
		support.write(root .. "/pob/manifest.xml", support.manifest(version))
	end
	return exe
end

-- The executable on a copy of PoB with one file of its `src` changed by `patch`. A spec
-- that uses it needs `after_each(support.clean_up)`.
function support.patched_pob(name, patch)
	local folder = support.temp_dir(support.on_cleanup)
	local exe = support.fake_root(folder)
	assert(support.mkdir(folder .. "/pob"))
	support.shell("cp", "-rsH", support.root .. "/pob/src", support.root .. "/pob/runtime", folder .. "/pob")
	local target = folder .. "/pob/src/" .. name
	local text = support.read(target)
	assert(os.remove(target))
	support.write(target, patch(text))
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

-- The error of a run that must have failed.
function support.error_of(result)
	luassert.are.equal(1, result.code, result.stdout .. result.stderr)
	return support.decode(result.stdout).error
end

-- Whether two values are the same, or two numbers are but for rounding.
function support.near(left, right)
	return left == right or type(left) == "number" and type(right) == "number"
		and math.abs(left - right) <= 1e-6 * math.max(math.abs(left), math.abs(right))
end

function support.assert_near(expected, value, name)
	luassert.is_true(support.near(expected, value),
		(name and name .. ": " or "") .. tostring(value) .. " is not " .. tostring(expected))
end

-- Fails when a secret shows in what a run printed or in the arguments of its calls to
-- curl, which are the `requests()` of the fake one.
function support.assert_hidden(secrets, result, requests)
	local seen = { result.stdout, result.stderr }
	for _, request in ipairs(requests) do
		seen[#seen + 1] = request.arguments
	end
	for _, secret in ipairs(secrets) do
		for _, text in ipairs(seen) do
			luassert.is_nil(text:find(secret, 1, true), "found " .. secret .. " in: " .. text)
		end
	end
end

-- The mods of an output by trade id, failing when one is listed twice.
function support.by_id(mods)
	local found = {}
	for _, mod in ipairs(mods) do
		assert(not found[mod.tradeId], "listed twice: " .. mod.tradeId)
		found[mod.tradeId] = mod
	end
	return found
end

local function command_line(args, options)
	local command = { "cd", support.quote(options.cwd or support.root), "&&", "env" }
	for key, value in pairs(options.env or {}) do
		command[#command + 1] = support.quote(key .. "=" .. value)
	end
	command[#command + 1] = "timeout " .. (options.timeout or "60")
	command[#command + 1] = support.quote(options.exe or support.exe)
	for _, arg in ipairs(args) do
		command[#command + 1] = support.quote(arg)
	end
	return table.concat(command, " ")
end

-- What sends requests to warm.lua (`input`) and the file with what it printed (`log`).
local warm
local function open_warm()
	-- 10-tests starts one for all of its shards, which read its requests from this pipe.
	local shared = os.getenv("POB_AGENT_SPEC_WARM")
	if shared then
		warm = { log = shared .. ".log", input = assert(io.open(shared, "w")) }
	else
		local folder = support.temp_dir()
		warm = { log = folder .. "/log" }
		-- It ends with the input, when this process does.
		warm.input = assert(io.popen("trap 'rm -rf " .. folder .. "' EXIT; luajit "
			.. support.quote(spec_dir .. "/warm.lua") .. " " .. support.quote(support.root)
			.. " >" .. support.quote(warm.log) .. " 2>&1", "w"))
	end
	warm.input:setvbuf("full")
end

-- Whether a run can use the PoB that warm.lua keeps loaded. Not when the test is about another
-- executable or the standard input, nor when it asks for a `cold` run, one of the executable.
local function can_be_warm(args, options)
	return (args[1] == "show" or args[1] == "stats" or args[1] == "trade" or args[1] == "simulate"
			or args[1] == "anoints" or args[1] == "weights")
		and not options.cold and not options.exe
		and not options.stdin and not options.stdin_open
end

-- Starts a run on the loaded PoB. Returns the `wait()` of support.start().
local function start_warm(args, options)
	if not warm then
		open_warm()
	end
	local folder = support.temp_dir()
	local files = { stdout = folder .. "/out", stderr = folder .. "/err", code = folder .. "/code" }
	support.shell("mkfifo", files.code)
	local code = assert(io.popen("timeout 120 cat " .. support.quote(files.code)))
	local request = dkjson.encode({
		fixture = args[2] == support.fixture,
		args = setmetatable(tablex.copy(args), { __jsontype = "array" }),
		env = setmetatable(tablex.copy(options.env or {}), { __jsontype = "object" }),
		cwd = options.cwd or support.root,
		timeout = tonumber(options.timeout or 60),
		stdout = files.stdout,
		stderr = files.stderr,
		code = files.code,
	}) .. "\n"
	-- A longer one could mix with those of the other shards.
	assert(#request <= 4096, "too long a request for warm.lua")
	assert(warm.input:write(request))
	assert(warm.input:flush())
	local running = {}
	function running.wait()
		local ended = code:read("*n")
		code:close()
		assert(ended, "the run on the loaded PoB gave no exit code: " .. (file.read(warm.log) or ""))
		local result = { code = ended, stdout = support.read(files.stdout), stderr = support.read(files.stderr) }
		support.remove(folder)
		return result
	end
	return running
end

-- Runs the executable and returns its exit code and both streams. Every run
-- has a timeout so a PoB prompt cannot hang the suite. With stdin_open, the
-- standard input is a pipe that never ends, so a read from it blocks; with stdin,
-- it is that text.
function support.run(args, options)
	options = options or {}
	if can_be_warm(args, options) then
		return start_warm(args, options).wait()
	end
	local command = command_line(args, options)
	local fifo
	if options.stdin_open then
		fifo = path.tmpname()
		os.remove(fifo)
		support.shell("mkfifo", fifo)
		-- Opened for reading and writing: the process itself keeps a writer.
		command = command .. " 0<>" .. support.quote(fifo)
	end
	local input
	if options.stdin then
		input = path.tmpname()
		support.write(input, options.stdin)
		command = command .. " <" .. support.quote(input)
	end

	local _, code, stdout, stderr = utils.executeex(command)
	if fifo then
		os.remove(fifo)
	end
	if input then
		os.remove(input)
	end
	return { code = code, stdout = stdout, stderr = stderr }
end

-- Starts the executable without waiting for it, for a test that has to act while
-- it runs. `stderr()` is what it has printed so far; `ended()` tells whether it is over;
-- `wait()` returns the same as run(). Such a run is always `cold`.
function support.start(args, options)
	options = options or {}
	assert(not options.stdin_open and not options.stdin, "start gives no standard input")
	local folder = support.temp_dir()
	local prefix = support.quote(folder .. "/run")
	local handle = assert(io.popen("{ " .. command_line(args, options) .. "; } </dev/null >" .. prefix
		.. ".out 2>" .. prefix .. ".err; echo $? >" .. prefix .. ".code"))
	local running = {}
	function running.stderr()
		return file.read(folder .. "/run.err") or ""
	end
	function running.ended()
		return path.exists(folder .. "/run.code") and true or false
	end
	function running.wait()
		-- The end of the output means that the shell, and so the run, is over.
		handle:read("*a")
		handle:close()
		local result = {
			code = tonumber(support.read(folder .. "/run.code")),
			stdout = support.read(folder .. "/run.out"),
			stderr = support.read(folder .. "/run.err"),
		}
		support.remove(folder)
		return result
	end
	return running
end

-- Runs the executable once per entry of `runs` ({ args, options }), a few at a time,
-- and returns the results in the same order. For runs that load a build, which take
-- seconds each and do not depend on each other. POB_AGENT_SPEC_RUNS sets how many: 10-tests,
-- which already runs tests at the same time, asks for one.
function support.run_all(runs)
	local at_once = tonumber(os.getenv("POB_AGENT_SPEC_RUNS")) or 4
	local results, started = {}, {}
	for index, run in ipairs(runs) do
		if index > at_once then
			results[index - at_once] = started[index - at_once].wait()
		end
		local options = run[2] or {}
		started[index] = (can_be_warm(run[1], options) and start_warm or support.start)(run[1], options)
	end
	for index = math.max(1, #runs - at_once + 1), #runs do
		results[index] = started[index].wait()
	end
	return results
end

-- For the `before` of a fake curl: what Ctrl-C in a terminal does while curl runs. It
-- reaches the tool, the shell in between and curl itself.
support.interrupt = "kill -INT $(cut -d ' ' -f 4 /proc/$PPID/stat) $PPID; exit 130"

-- Puts a fake `curl` in a folder. It gives the answers in order, one per call: each
-- is the text of an HTTP response (`response`) or the exit code of a failure (`exit`),
-- and may have a shell command to run before it (`before`).
-- Put `path` first on the PATH; `requests()` lists what each call received: its
-- `arguments`, one per line, the `configuration` on its standard input and the `options`
-- with a value in it.
function support.fake_curl(folder, answers)
	support.mkdir(folder .. "/bin")
	local quoted = support.quote(folder)
	support.write(folder .. "/bin/curl", table.concat({
		"#!/bin/sh",
		"cd " .. quoted .. " || exit 99",
		"call=1; while [ -e $call.arguments ]; do call=$((call + 1)); done",
		"printf '%s\\n' \"$@\" >$call.arguments",
		"[ -e $call.exit ] || cat >$call.config",
		"[ ! -e $call.before ] || . ./$call.before",
		"[ -e $call.response ] && cat $call.response",
		"[ ! -e $call.exit ] || exit $(cat $call.exit)",
	}, "\n") .. "\n")
	support.shell("chmod", "+x", folder .. "/bin/curl")

	for call, answer in ipairs(answers) do
		for name, value in pairs(answer) do
			support.write(folder .. "/" .. call .. "." .. name, tostring(value))
		end
	end

	local fake = { path = folder .. "/bin:" .. os.getenv("PATH") }
	function fake.requests()
		local requests = {}
		while path.exists(folder .. "/" .. #requests + 1 .. ".arguments") do
			local prefix = folder .. "/" .. #requests + 1
			local configuration, options = file.read(prefix .. ".config") or "", {}
			for name, value in configuration:gmatch('([%w-]+) = "([^\n]*)"\n') do
				options[name] = value:gsub("\\(.)", "%1")
			end
			requests[#requests + 1] = {
				arguments = support.read(prefix .. ".arguments"),
				configuration = configuration,
				options = options,
			}
		end
		return requests
	end
	return fake
end

return support
