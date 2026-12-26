-- The command line: parses arguments, calls the modules and prints one JSON
-- document. A future MCP server would be another layer at this same level.
local argparse = require("argparse")
local build_input = require("build_input")
local http = require("http")
local json = require("json")
local loader = require("loader")
local mods = require("mods")
local session = require("session")
local stats = require("stats")
local trade_query = require("trade_query")
local trade_request = require("trade_request")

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
	trade = "pob-agent trade <build> --request <file> --query-only",
	login = "pob-agent login [--status | --timeout <seconds>]",
}

-- How long the login waits for the browser, in seconds, unless --timeout says otherwise.
local login_timeout = 300

local function usage_error(message, command)
	local all = table.concat({ usage.stats, usage.mods, usage.trade, usage.login }, " | ")
	return fail("usage", message .. "; usage: " .. (usage[command] or all), 2)
end

-- A command that takes exactly one argument, or none without `argument`. argparse
-- answers to one too many only with "too many arguments", so a catch-all names it instead.
local function add_command(parser, name, argument)
	local command = parser:command(name):add_help(false)
	if argument then
		command:argument(argument):convert(function(value)
			if value == "" then
				return nil, "missing " .. argument
			end
			return value
		end)
	end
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
	local trade = add_command(parser, "trade", "build")
	trade:option("--request"):count(1):overwrite(false)
	trade:flag("--query-only")
	local login = add_command(parser, "login")
	login:mutex(
		login:flag("--status"),
		login:option("--timeout"):overwrite(false):convert(function(value)
			if not value:match("^[1-9]%d*$") then
				return nil, "'--timeout' is not a whole number of seconds: '" .. value .. "'"
			end
			return tonumber(value)
		end)
	)
	return parser
end

-- argparse takes "--" as the end of the options and "-" as a plain argument.
-- Neither can stand for the command or for a build; `mods` takes both, to search
-- for a text that starts with a dash, and `trade` takes "-" as the request.
local function refused_dash(argv)
	if argv[1] == "--" then
		return "unknown command '--'"
	elseif usage[argv[1]] and argv[1] ~= "mods" then
		for position, argument in ipairs(argv) do
			local is_request = argument == "-" and argv[position - 1] == "--request"
			if (argument == "-" or argument == "--") and not is_request then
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

-- Boots PoB for the build named on the command line. Returns PoB's handle (`pob`),
-- the build's file (`input`) and its parsed Build element (`element`).
local function open_build(argument, root)
	local input, input_err = build_input.load(argument)
	if not input then
		return nil, input_err
	end
	local pob, boot_err = loader.boot(root)
	if not pob then
		return nil, boot_err
	end
	local build_element, check_err = build_input.check(input)
	if not build_element then
		return nil, check_err
	end
	return { pob = pob, input = input, element = build_element }
end

local function run_stats(args, root)
	local opened, open_err = open_build(args.build, root)
	if not opened then
		return fail(open_err.code, open_err.message, 1)
	end
	local input = opened.input

	local saved, check_err
	if args.check then
		saved, check_err = stats.saved(opened.element)
		if not saved then
			return fail(check_err.code, check_err.message .. ": " .. input.path, 1)
		end
		if saved.count == 0 then
			return fail("no_saved_stats", "the build file has no saved stats; save the build in the GUI first: "
				.. input.path, 1)
		end
	end

	local build, load_err = opened.pob.load(input.xml, input.name)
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

local function run_trade(args, root)
	if not args.query_only then
		return fail("search_unavailable", "the search is not available yet; add --query-only to print its query", 1)
	end
	local request, request_err = trade_request.load(args.request)
	if not request then
		return fail(request_err.code, request_err.message, 1)
	end
	local opened, open_err = open_build(args.build, root)
	if not opened then
		return fail(open_err.code, open_err.message, 1)
	end
	local input = opened.input
	local mod_files, files_err = loader.data(root, trade_query.files)
	if not mod_files then
		return fail(files_err.code, files_err.message, 1)
	end
	local build, load_err = opened.pob.load(input.xml, input.name)
	if not build then
		return fail(load_err.code, load_err.message, 1)
	end
	local result, query_err = trade_query.build(build, request, mod_files)
	if not result then
		return fail(query_err.code, query_err.message, 1)
	end
	result.build = { name = input.name }
	write_json(result)
	return 0
end

local function run_login(args, root)
	if args.status then
		write_json(session.status())
		return 0
	end
	local sha2, sha2_err = loader.library(root, "sha2")
	if not sha2 then
		return fail(sha2_err.code, sha2_err.message, 1)
	end
	local result, login_err = session.login({
		download = http.downloader("Path of Building/" .. loader.version(root)),
		sha2 = sha2,
		timeout = args.timeout or login_timeout,
		announce = function(address)
			io.stderr:write("Open this address in a browser to sign in:\n", address, "\n")
		end,
	})
	if not result then
		return fail(login_err.code, login_err.message, 1)
	end
	write_json(result)
	return 0
end

local commands = { stats = run_stats, mods = run_mods, trade = run_trade, login = run_login }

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
