-- The command line: parses arguments, calls the modules and prints one JSON
-- document, or the plain text of the help. A future MCP server would be another
-- layer at this same level.
local argparse = require("argparse")
local file = require("pl.file")
local anoints = require("anoints")
local anoints_request = require("anoints_request")
local browser = require("browser")
local build_input = require("build_input")
local evaluation = require("evaluation")
local exchange = require("exchange")
local http = require("http")
local json = require("json")
local loader = require("loader")
local mod_tags = require("mod_tags")
local mods = require("mods")
local recorder = require("recorder")
local saved_result = require("saved_result")
local session = require("session")
local show = require("show")
local simulate_request = require("simulate_request")
local simulation = require("simulation")
local stats = require("stats")
local trade_query = require("trade_query")
local trade_request = require("trade_request")
local trade_search = require("trade_search")
local weights = require("weights")
local weights_request = require("weights_request")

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
	trade = "pob-agent trade <build> --request <file> [--query-only]",
	simulate = "pob-agent simulate <build> --request <file>",
	anoints = "pob-agent anoints <build> [--request <file>]",
	weights = "pob-agent weights <build> <slot> [--request <file>]",
	show = "pob-agent show <build> [--slot <slot>]",
	open = "pob-agent open <result> <position>",
	login = "pob-agent login [--status]",
}

-- How long the login waits for the browser, in seconds.
local login_timeout = 300

-- Where the help of the command is, or the general one when it is not a command.
local function see_help(command)
	return "see `pob-agent " .. (usage[command] and command .. " " or "") .. "--help`"
end

local function usage_error(message, command)
	local all = table.concat({ usage.stats, usage.mods, usage.trade, usage.simulate, usage.anoints, usage.weights,
		usage.show, usage.open, usage.login }, " | ")
	return fail("usage", message .. "; usage: " .. (usage[command] or all) .. "; " .. see_help(command), 2)
end

-- Prints the error of a command. That of a wrong request says where its fields are described.
local function command_error(err, command)
	local message = err.message
	if err.code == "invalid_request" then
		message = message .. "; " .. see_help(command)
	end
	return fail(err.code, message, 1)
end

-- Whether the arguments ask for help, in any position. After "--" they are plain text.
local function asks_for_help(argv)
	for _, argument in ipairs(argv) do
		if argument == "--" then
			return false
		elseif argument == "--help" or argument == "-h" then
			return true
		end
	end
	return false
end

-- Prints the help of the command, or the general one. It is written by hand in agent/help, for an
-- agent to read: argparse's own has only the names of the arguments.
local function print_help(root, command)
	io.write(assert(file.read(root .. "/agent/help/" .. (command or "overview") .. ".txt")))
	return 0
end

-- A command that takes exactly the named arguments. argparse answers to one too many only
-- with "too many arguments", so a catch-all names it instead.
local function add_command(parser, name, ...)
	local command = parser:command(name):add_help(false)
	for _, argument in ipairs({ ... }) do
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

-- argparse's own help stays off: print_help() takes its place.
local function build_parser()
	local parser = argparse("pob-agent"):add_help(false):require_command(false):command_target("command")
	add_command(parser, "stats", "build"):flag("--check")
	add_command(parser, "mods", "text"):option("--category"):overwrite(false)
	local trade = add_command(parser, "trade", "build")
	trade:option("--request"):count(1):overwrite(false)
	trade:flag("--query-only")
	add_command(parser, "simulate", "build"):option("--request"):count(1):overwrite(false)
	add_command(parser, "anoints", "build"):option("--request"):overwrite(false)
	add_command(parser, "weights", "build", "slot"):option("--request"):overwrite(false)
	add_command(parser, "show", "build"):option("--slot"):overwrite(false)
	add_command(parser, "open", "result", "position")
	add_command(parser, "login"):flag("--status")
	return parser
end

-- argparse takes "--" as the end of the options and "-" as a plain argument.
-- Neither can stand for the command or for a build; `mods` takes both, to search
-- for a text that starts with a dash, and `--request` takes "-".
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

-- What sends the requests, under PoB's name and version.
local function downloader(root)
	return http.downloader("Path of Building/" .. loader.version(root))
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

-- What records the responses of the search, when the environment asks for it.
local function open_recorder()
	local folder = os.getenv("POB_AGENT_RECORD_DIR")
	if not folder or folder == "" then
		return nil
	end
	return recorder.open(folder)
end

-- What a search needs to reach the trade site, as trade_search.run() takes it. `record` is
-- what open_recorder() returned.
local function open_network(root, record)
	local download = downloader(root)
	return {
		download = download,
		record = record,
		token = function()
			return session.token(download)
		end,
		announce = function(seconds)
			io.stderr:write("Waiting ", seconds, " s: the trade site limits how often it can be asked\n")
		end,
	}
end

-- Runs the generated query on the trade site, judges what it finds in the build and
-- converts the prices. `mod_files` holds PoB's files of mod_sources.
local function search_trade(build, generated, request, network, mod_files)
	local found, fetch_more, search_err = trade_search.run(generated.query, request, network,
		mod_tags.writer(mod_files))
	if not found then
		return nil, search_err
	end
	local judged, judge_err = evaluation.judge(build, found, request, fetch_more)
	if not judged then
		return nil, judge_err
	end
	local result, prices_err = exchange.add_prices(judged, network)
	if not result then
		return nil, prices_err
	end
	result.slot = generated.slot
	result.fullDpsSource = generated.fullDpsSource
	return result
end

local function run_trade(args, root)
	local request, request_err = trade_request.load(args.request)
	if not request then
		return command_error(request_err, args.command)
	end
	local record, record_err
	if not args.query_only then
		record, record_err = open_recorder()
		if record_err then
			return fail(record_err.code, record_err.message, 1)
		end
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
		return command_error(query_err, args.command)
	end
	if not args.query_only then
		local search_err
		result, search_err = search_trade(build, result, request, open_network(root, record), mod_files)
		if not result then
			return command_error(search_err, args.command)
		end
	end
	result.build = { name = input.name }
	write_json(result)
	return 0
end

-- Loads the request before PoB starts, which changes the current folder: the request and the
-- results that it names are relative to it. Boots PoB and runs the command on the loaded build,
-- writing its result with the build's name.
local function run_with_request(args, root, load_request, command)
	local request, request_err = load_request(args.request)
	if not request then
		return command_error(request_err, args.command)
	end
	local opened, open_err = open_build(args.build, root)
	if not opened then
		return fail(open_err.code, open_err.message, 1)
	end
	local input = opened.input
	local build, load_err = opened.pob.load(input.xml, input.name)
	if not build then
		return fail(load_err.code, load_err.message, 1)
	end
	local result, command_err = command(build, request)
	if not result then
		return command_error(command_err, args.command)
	end
	result.build = { name = input.name }
	write_json(result)
	return 0
end

local function run_simulate(args, root)
	return run_with_request(args, root, simulate_request.load, function(build, request)
		return simulation.run(build, request.changes)
	end)
end

local function run_anoints(args, root)
	return run_with_request(args, root, anoints_request.load, anoints.run)
end

local function run_show(args, root)
	local opened, open_err = open_build(args.build, root)
	if not opened then
		return fail(open_err.code, open_err.message, 1)
	end
	local input = opened.input
	local build, load_err = opened.pob.load(input.xml, input.name)
	if not build then
		return fail(load_err.code, load_err.message, 1)
	end
	local mod_files, files_err = loader.data(root, show.files)
	if not mod_files then
		return fail(files_err.code, files_err.message, 1)
	end
	local result, show_err = show.run(build, args.slot, mod_files)
	if not result then
		return command_error(show_err, args.command)
	end
	result.build = { name = input.name }
	write_json(result)
	return 0
end

local function run_weights(args, root)
	return run_with_request(args, root, weights_request.load, function(build, request)
		local mod_files, files_err = loader.data(root, weights.files)
		if not mod_files then
			return nil, files_err
		end
		return weights.run(build, args.slot, request, mod_files)
	end)
end

local function sign_in(root)
	local sha2, sha2_err = loader.library(root, "sha2")
	if not sha2 then
		return nil, sha2_err
	end
	return session.login({
		download = downloader(root),
		sha2 = sha2,
		timeout = login_timeout,
		announce = function(address)
			io.stderr:write("Open this address in a browser to sign in:\n", address, "\n")
		end,
	})
end

local function run_login(args, root)
	local result, err
	if args.status then
		result, err = session.status()
	else
		result, err = sign_in(root)
	end
	if not result then
		return fail(err.code, err.message, 1)
	end
	write_json(result)
	return 0
end

local function run_open(args)
	local position = args.position:find("^%d+$") and tonumber(args.position) or 0
	if position < 1 then
		return usage_error("the position must be a whole number from 1 on, not '" .. args.position .. "'", "open")
	end
	local listing, listing_err = saved_result.listing(args.result, position)
	if not listing then
		return fail(listing_err.code, listing_err.message, 1)
	end
	local opened, open_err = browser.open(listing.url)
	if not opened then
		return fail(open_err.code, open_err.message, 1)
	end
	-- Without the address: whoever sees it here may copy it by hand and get it wrong.
	write_json({ opened = {
		position = position,
		name = listing.name,
		price = listing.price,
		seller = listing.seller,
	} })
	return 0
end

local commands = {
	stats = run_stats,
	mods = run_mods,
	trade = run_trade,
	simulate = run_simulate,
	anoints = run_anoints,
	weights = run_weights,
	show = run_show,
	open = run_open,
	login = run_login,
}

function cli.main(argv, root)
	if asks_for_help(argv) and (usage[argv[1]] or argv[1] == "--help" or argv[1] == "-h") then
		return print_help(root, usage[argv[1]] and argv[1])
	end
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
