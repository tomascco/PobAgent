-- Runs the tool for the specs on a PoB that is already loaded, since loading it takes most of
-- the time of a run. It loads PoB once and then, for each request, forks: every run gets its
-- own copy of the process as it was right after the load, so no run sees another one. The runs
-- on the fixture, most of them, are copies of a second process that has loaded that build too.
-- 10-tests or support.run() starts it with the folder of the repository, and support.run() sends
-- the requests on its standard input, one line of JSON each: whether the build is the `fixture`,
-- the `args`, `env` and `cwd` of the run, the seconds of its `timeout`, the files for `stdout`
-- and `stderr`, and the pipe that gets its exit `code`.
local ffi = require("ffi")

ffi.cdef([[
	int fork(void);
	int waitpid(int pid, int *status, int options);
	int open(const char *path, int flags, ...);
	int dup2(int from, int to);
	int close(int fd);
	int pipe(int fds[2]);
	ssize_t write(int fd, const void *data, size_t size);
	int setenv(const char *name, const char *value, int overwrite);
	unsigned int alarm(unsigned int seconds);
	void _exit(int status);
]])
local C = ffi.C
-- Linux's O_WRONLY | O_CREAT | O_TRUNC.
local for_output = 1 + 64 + 512

local root = arg[1]
local main = root .. "/agent/src/main.lua"

local own_modules = {}
for name in io.popen("ls '" .. root .. "/agent/src'"):lines() do
	own_modules[#own_modules + 1] = name:match("^(.*)%.lua$")
end

-- The same steps as main.lua, up to where the tool loads PoB.
package.path = root .. "/agent/src/?.lua;" .. package.path:gsub("^%./%?%.lua;", "")
package.cpath = package.cpath:gsub("^%./%?%.so;", "")
require("guard").install()
require("cli")
local dkjson = require("dkjson")
local lfs = require("lfs")
local loader = require("loader")
local fixture_path = root .. "/agent/spec/fixtures/gui-build.xml"
local fixture = require("build_input").load(fixture_path)
local mod_files = require("trade_query").files
local pob, boot_err = loader.boot(root)
assert(pob, boot_err and boot_err.message)
local loaded_in = lfs.currentdir()
local mod_data = assert(loader.data(root, mod_files))

loader.boot = function()
	assert(lfs.chdir(loaded_in))
	return pob
end
local read_data = loader.data
loader.data = function(folder, names)
	for _, name in ipairs(names) do
		if not mod_data[name] then
			return read_data(folder, names)
		end
	end
	return mod_data
end
-- Each run loads the rest of the tool again, after its LUA_INIT, which may replace what a
-- module takes when it loads.
for _, name in ipairs(own_modules) do
	if name ~= "loader" and name ~= "guard" then
		package.loaded[name] = nil
	end
end

local function redirect(path, flags, fd)
	local opened = C.open(path, flags, ffi.new("int", 384)) -- 0600
	assert(opened >= 0, "cannot open " .. path)
	C.dup2(opened, fd)
	C.close(opened)
end

local function run(request)
	redirect("/dev/null", 0, 0)
	redirect(request.stdout, for_output, 1)
	redirect(request.stderr, for_output, 2)
	assert(lfs.chdir(request.cwd))
	for name, value in pairs(request.env) do
		C.setenv(name, value, 1)
	end
	C.setenv("POB_AGENT_ROOT", root, 1)
	C.alarm(request.timeout)
	local init = os.getenv("LUA_INIT")
	if init then
		assert(loadstring(init))()
	end
	request.args[0] = main
	arg = request.args -- luacheck: ignore 121
	dofile(main)
end

-- Leaves no garbage for the copies to collect: a collection writes to every object, so each copy
-- would soon take as much memory as the original.
local function tidy()
	collectgarbage()
	collectgarbage()
end

-- Answers a request from a copy of this process.
local function answer(request)
	io.stdout:flush()
	io.stderr:flush()
	if C.fork() == 0 then
		local child = C.fork()
		if child == 0 then
			local ok, err = xpcall(run, debug.traceback, request)
			-- main.lua ends the process, so only a failure gets here.
			io.stderr:write("luajit: ", tostring(ok and "main.lua returned" or err), "\n")
			io.stderr:flush()
			C._exit(1)
		end
		local status = ffi.new("int[1]")
		C.waitpid(child, status, 0)
		-- The exit code, or 128 and the signal, as in a shell.
		local signal = status[0] % 128
		local code = signal == 0 and math.floor(status[0] / 256) % 256 or 128 + signal
		redirect(request.code, 1, 1)
		io.stdout:write(code, "\n")
		io.stdout:flush()
		C._exit(0)
	end
	-- Those that ended since the last request.
	while C.waitpid(-1, nil, 1) > 0 do end
end

-- Starts the process with the fixture loaded, and returns what sends it a request.
local function open_fixture()
	local ends = ffi.new("int[2]")
	assert(C.pipe(ends) == 0)
	if C.fork() == 0 then
		C.close(ends[1])
		local build = assert(pob.load(fixture.xml, fixture.name))
		local load = pob.load
		pob.load = function(xml, name)
			if xml == fixture.xml and name == fixture.name then
				return build
			end
			return load(xml, name)
		end
		tidy()
		for line in assert(io.open("/dev/fd/" .. ends[0])):lines() do
			answer(assert(dkjson.decode(line)))
		end
		io.stderr:flush()
		C._exit(0)
	end
	C.close(ends[0])
	return function(line)
		line = line .. "\n"
		assert(C.write(ends[1], line, #line) == #line)
	end
end

tidy()
local send_to_fixture
for line in io.lines() do
	local request = assert(dkjson.decode(line))
	if request.fixture then
		send_to_fixture = send_to_fixture or open_fixture()
		send_to_fixture(line)
	else
		answer(request)
	end
end
