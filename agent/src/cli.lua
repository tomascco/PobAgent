-- The command line: parses arguments, calls the modules and prints one JSON
-- document. A future MCP server would be another layer at this same level.
local build_input = require("build_input")
local json = require("json")
local loader = require("loader")
local stats = require("stats")

local cli = {}

local usage = "usage: pob-agent stats <build> [--check]"

local function write_json(value)
	io.write(json.encode(value), "\n")
	io.flush()
end

local function fail(code, message, status)
	write_json({ error = { code = code, message = message } })
	return status
end

-- One build argument and the optional --check flag, in any order.
local function parse_args(argv)
	local target
	local check = false
	for index = 2, #argv do
		local argument = argv[index]
		if argument == "--check" then
			check = true
		elseif argument:sub(1, 1) == "-" then
			return nil, nil, "unknown option '" .. argument .. "'"
		elseif target then
			return nil, nil, "unexpected argument '" .. argument .. "'"
		elseif argument == "" then
			return nil, nil, "missing build"
		else
			target = argument
		end
	end
	if not target then
		return nil, nil, "missing build"
	end
	return target, check
end

function cli.main(argv, root)
	local command = argv[1]
	if not command then
		return fail("usage", "missing command; " .. usage, 2)
	end
	if command ~= "stats" then
		return fail("usage", "unknown command '" .. command .. "'; " .. usage, 2)
	end

	local target, check, usage_error = parse_args(argv)
	if not target then
		return fail("usage", usage_error .. "; " .. usage, 2)
	end

	local input, input_err = build_input.load(target)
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
	if check then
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
	if check then
		data.check = stats.check(data, saved)
		if #data.check.mismatches > 0 then
			status = 3
		end
	end

	write_json(data)
	return status
end

return cli
