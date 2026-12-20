-- The command line: parses arguments, calls the modules and prints one JSON
-- document. A future MCP server would be another layer at this same level.
local build_input = require("build_input")
local json = require("json")
local loader = require("loader")
local stats = require("stats")

local cli = {}

local usage = "usage: pob-agent stats <build>"

local function write_json(value)
	io.write(json.encode(value), "\n")
	io.flush()
end

local function fail(code, message, status)
	write_json({ error = { code = code, message = message } })
	return status
end

function cli.main(argv, root)
	local command = argv[1]
	if not command then
		return fail("usage", "missing command; " .. usage, 2)
	end
	if command ~= "stats" then
		return fail("usage", "unknown command '" .. command .. "'; " .. usage, 2)
	end

	local target = argv[2]
	if not target or target == "" then
		return fail("usage", "missing build; " .. usage, 2)
	end
	if target:sub(1, 1) == "-" then
		return fail("usage", "unknown option '" .. target .. "'; " .. usage, 2)
	end
	if argv[3] then
		return fail("usage", "unexpected argument '" .. argv[3] .. "'; " .. usage, 2)
	end

	local input, input_err = build_input.load(target)
	if not input then
		return fail(input_err.code, input_err.message, 1)
	end

	local pob, boot_err = loader.boot(root)
	if not pob then
		return fail(boot_err.code, boot_err.message, 1)
	end

	local valid, invalid_err = build_input.check(input)
	if not valid then
		return fail(invalid_err.code, invalid_err.message, 1)
	end

	local build, load_err = pob.load(input.xml, input.name)
	if not build then
		return fail(load_err.code, load_err.message, 1)
	end

	local ok, data = pcall(stats.from_build, build, input.name)
	if not ok then
		return fail("stats_failed", "could not read the build's stats: " .. tostring(data), 1)
	end

	write_json(data)
	return 0
end

return cli
