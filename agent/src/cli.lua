-- The command line: parses arguments, calls the modules and prints one JSON
-- document. A future MCP server would be another layer at this same level.
local argparse = require("argparse")
local build_input = require("build_input")
local json = require("json")
local loader = require("loader")
local mods = require("mods")
local stats = require("stats")

local cli = {}

local function write_json(value)
	io.write(json.encode(value), "\n")
	io.flush()
end

local function fail(code, message, status)
	write_json({ error = { code = code, message = message } })
	return status
end

local usage = {
	stats = "pob-agent stats <build> [--check]",
	mods = "pob-agent mods <text> [--category <category>]",
}

local function usage_error(message, command)
	return fail("usage", message .. "; usage: " .. (usage[command] or usage.stats .. " | " .. usage.mods), 2)
end

-- A command that takes exactly one argument. argparse answers to a second one
-- only with "too many arguments", so a catch-all names it instead.
local function add_command(parser, name, argument)
	local command = parser:command(name):add_help(false)
	command:argument(argument):convert(function(value)
		if value == "" then
			return nil, "missing " .. argument
		end
		return value
	end)
	command:argument("extra"):args("*"):convert(function(value)
		return nil, "unexpected argument '" .. value .. "'"
	end)
	return command
end

-- argparse's own help is plain text and would break the promise that standard
-- output is always one JSON document, so it stays off.
local function build_parser()
	local parser = argparse("pob-agent"):add_help(false):require_command(false):command_target("command")
	add_command(parser, "stats", "build"):flag("--check")
	add_command(parser, "mods", "text"):option("--category"):overwrite(false)
	return parser
end

-- argparse takes "--" as the end of the options and "-" as a plain argument.
-- Neither can stand for the command or be given to `stats`; `mods` takes both,
-- to search for a text that starts with a dash.
local function refused_dash(argv)
	if argv[1] == "--" then
		return "unknown command '--'"
	elseif argv[1] == "stats" then
		for _, argument in ipairs(argv) do
			if argument == "-" or argument == "--" then
				return "unknown option '" .. argument .. "'"
			end
		end
	end
	return nil
end

-- argparse reads "-foo" as a group of one-letter options and names only the
-- first, "-f". No command has such options, so name the argument as it was given.
local function with_whole_argument(message, argv)
	return (message:gsub("^unknown option '(%-[^-])'", function(option)
		for _, argument in ipairs(argv) do
			if argument:sub(1, 2) == option then
				return "unknown option '" .. argument .. "'"
			end
		end
	end))
end

local function run_mods(args, root)
	if not args.text:find("%S") then
		return usage_error("missing text", "mods")
	end
	local data, data_err = loader.data(root, mods.files)
	if not data then
		return fail(data_err.code, data_err.message, 1)
	end
	local ok, found, search_err = pcall(mods.search, data, args.text, args.category)
	if not ok then
		return fail("pob_data_failed", "cannot understand PoB's trade mods: " .. tostring(found), 1)
	elseif not found then
		return fail(search_err.code, search_err.message, 1)
	end
	write_json({ mods = found })
	return 0
end

local function run_stats(args, root)
	local input, input_err = build_input.load(args.build)
	if not input then
		return fail(input_err.code, input_err.message, 1)
	end

	local pob, boot_err = loader.boot(root)
	if not pob then
		return fail(boot_err.code, boot_err.message, 1)
	end

	local build_element, check_err = build_input.check(input)
	if not build_element then
		return fail(check_err.code, check_err.message, 1)
	end

	local saved
	if args.check then
		saved, check_err = stats.saved(build_element)
		if not saved then
			return fail(check_err.code, check_err.message .. ": " .. input.path, 1)
		end
		if saved.count == 0 then
			return fail("no_saved_stats", "the build file has no saved stats; save the build in the GUI first: "
				.. input.path, 1)
		end
	end

	local build, load_err = pob.load(input.xml, input.name)
	if not build then
		return fail(load_err.code, load_err.message, 1)
	end

	local ok, data = pcall(stats.from_build, build, input.name)
	if not ok then
		return fail("stats_failed", "could not read the build's stats: " .. tostring(data), 1)
	end

	local status = 0
	if args.check then
		data.check = stats.check(data, saved)
		if #data.check.mismatches > 0 then
			status = 3
		end
	end

	write_json(data)
	return status
end

local commands = { stats = run_stats, mods = run_mods }

function cli.main(argv, root)
	local refused = refused_dash(argv)
	if refused then
		return usage_error(refused, argv[1])
	end
	local ok, args = build_parser():pparse(argv)
	if not ok then
		-- No option comes before the command, so the command is always argv[1].
		-- argparse says "missing argument 'build'" and puts its tips on a new line.
		local message = with_whole_argument(args, argv):gsub("^missing argument '(.-)'$", "missing %1"):gsub("\n", "; ")
		return usage_error(message, argv[1])
	end
	if not args.command then
		return usage_error("missing command")
	end
	return commands[args.command](args, root)
end

return cli
