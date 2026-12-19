-- Shared helpers for the process-level specs. A test runs the `pob-agent`
-- executable and looks only at standard output, standard error and the exit
-- code; it never reaches into the loader or PoB's objects.
local support = {}

local function pwd()
	local pipe = assert(io.popen("pwd"))
	local dir = pipe:read("*l")
	pipe:close()
	return dir
end

local function absolute(path)
	if path:sub(1, 1) == "/" then
		return path
	end
	return pwd() .. "/" .. path
end

local source = debug.getinfo(1, "S").source
if source:sub(1, 1) == "@" then
	source = source:sub(2)
end
local spec_dir = source:match("^(.*)/[^/]*$") or "."
local root = spec_dir:match("^(.*)/agent/spec$")
if not root then
	if spec_dir == "agent/spec" then
		root = "."
	else
		root = spec_dir
	end
end

support.root = absolute(root)
support.exe = support.root .. "/pob-agent"
support.fixture = support.root .. "/agent/spec/fixtures/gui-build.xml"

function support.quote(value)
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

function support.read(path)
	local file = assert(io.open(path, "rb"))
	local text = file:read("*a")
	file:close()
	return text
end

function support.write(path, text)
	local file = assert(io.open(path, "wb"))
	file:write(text)
	file:close()
end

function support.copy(source_path, target_path)
	support.write(target_path, support.read(source_path))
end

-- A new temporary folder. Pass busted's `finally` to have it removed when
-- the test ends, whether it passes or fails.
function support.temp_dir(finally)
	local dir = os.tmpname()
	os.remove(dir)
	assert(os.execute("mkdir -p " .. support.quote(dir)) == 0)
	if finally then
		finally(function()
			support.remove(dir)
		end)
	end
	return dir
end

-- Removes a temporary folder, including the parts a test made read-only.
function support.remove(path)
	os.execute("chmod -R u+w " .. support.quote(path) .. " 2>/dev/null; rm -rf " .. support.quote(path))
end

-- A copy of the repository's layout in dir: the pob-agent executable (copied,
-- since the executable finds its root by resolving symbolic links) and a link
-- to agent/. The test decides what pob/ holds.
function support.fake_root(dir)
	assert(os.execute("cp " .. support.quote(support.exe) .. " " .. support.quote(dir .. "/pob-agent")) == 0)
	assert(os.execute("ln -s " .. support.quote(support.root .. "/agent") .. " " .. support.quote(dir .. "/agent")) == 0)
	return dir .. "/pob-agent"
end

-- Decodes one JSON document, rejecting anything after it. dkjson comes from
-- PoB's runtime, which the main tests need anyway.
function support.decode(text)
	local runtime = support.root .. "/pob/runtime/lua"
	package.path = runtime .. "/?.lua;" .. runtime .. "/?/init.lua;" .. package.path
	local dkjson = require("dkjson")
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
	local cwd = options.cwd or support.root
	local stdout_path = os.tmpname()
	local stderr_path = os.tmpname()
	local status_path = os.tmpname()
	local fifo_path
	if options.stdin_open then
		fifo_path = os.tmpname()
		os.remove(fifo_path)
		assert(os.execute("mkfifo " .. support.quote(fifo_path)) == 0)
	end

	local command = { "cd", support.quote(cwd), "&&" }
	for key, value in pairs(options.env or {}) do
		command[#command + 1] = key .. "=" .. support.quote(value)
	end
	command[#command + 1] = "timeout"
	command[#command + 1] = options.timeout or "60"
	command[#command + 1] = support.quote(options.exe or support.exe)
	for _, arg in ipairs(args) do
		command[#command + 1] = support.quote(arg)
	end
	if fifo_path then
		-- Opened for reading and writing: the process itself keeps a writer.
		command[#command + 1] = "0<>" .. support.quote(fifo_path)
	end
	command[#command + 1] = ">" .. support.quote(stdout_path)
	command[#command + 1] = "2>" .. support.quote(stderr_path)
	command[#command + 1] = "; echo $? >" .. support.quote(status_path)

	os.execute(table.concat(command, " "))
	local result = {
		code = tonumber(support.read(status_path)) or -1,
		stdout = support.read(stdout_path),
		stderr = support.read(stderr_path),
	}
	os.remove(stdout_path)
	os.remove(stderr_path)
	os.remove(status_path)
	if fifo_path then
		os.remove(fifo_path)
	end
	return result
end

return support
