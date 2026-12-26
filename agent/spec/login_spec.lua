local lfs = require("lfs")
local mime = require("mime")
local socket = require("socket")
local url = require("socket.url")
local utils = require("pl.utils")
local support = require("support")
local decode = support.decode

local access_token = "access0123456789abcdef"
local refresh_token = "refresh0123456789abcdef"
local ports = { 49082, 49083, 49084 }

local function http_response(status, body)
	return "HTTP/2 " .. status .. " \r\ncontent-type: application/json\r\n\r\n" .. body
end

local function token_answer(access, refresh)
	return {
		response = http_response(200, '{"access_token":"' .. access .. '","expires_in":36000,'
			.. '"token_type":"bearer","scope":"account:trade","refresh_token":"' .. refresh .. '"}'),
	}
end

local function parameters(query)
	local found = {}
	for name, value in query:gmatch("([^&=]+)=([^&]*)") do
		found[name] = url.unescape(value)
	end
	return found
end

-- What to undo after each test. busted runs only the last `finally` of a test, and
-- some of these make several folders.
local cleanups = {}
local function on_cleanup(cleanup)
	cleanups[#cleanups + 1] = cleanup
end

after_each(function()
	for _, cleanup in ipairs(cleanups) do
		cleanup()
	end
	cleanups = {}
end)

-- An empty home folder and a `curl` with the given answers.
local function sandbox(answers)
	local folder = support.temp_dir(on_cleanup)
	support.mkdir(folder .. "/home")
	local curl = support.fake_curl(folder .. "/curl", answers or {})
	return {
		curl = curl,
		home = folder .. "/home",
		env = { HOME = folder .. "/home", PATH = curl.path },
		config = folder .. "/home/.config/pob-agent",
	}
end

-- Runs a script against the tool's modules, for what no command reaches, in a process
-- of its own with the guard on, as in the executable. The script has `root` and
-- answers with `reply(value, err)`; this returns the arguments of support.run.
local function script_run(box, lines)
	local script = table.concat({
		'local root = "' .. support.root .. '"',
		'package.path = root .. "/agent/src/?.lua;" .. package.path',
		'require("guard").install()',
		'local function reply(value, err)',
		'	io.write(require("json").encode({ value = value, error = err }))',
		'end',
		lines,
	}, "\n")
	return { "-e", script }, { exe = "luajit", env = box.env }
end

local function run_script(box, lines)
	local result = support.run(script_run(box, lines))
	assert.are.equal(0, result.code, result.stdout .. result.stderr)
	return decode(result.stdout)
end

-- The login with a time limit of its own: the command always waits minutes.
local function login_script(seconds)
	return [[
		reply(require("session").login({
			sha2 = require("loader").library(root, "sha2"),
			timeout = ]] .. seconds .. [[,
			announce = function(address)
				io.stderr:write(address, "\n")
			end,
		}))
	]]
end

-- Waits until the condition holds, or for that many seconds. Returns what it gave last.
local function wait_until(condition, seconds)
	local give_up = socket.gettime() + seconds
	local held = condition()
	while not held and socket.gettime() < give_up do
		socket.sleep(0.02)
		held = condition()
	end
	return held
end

-- Starts a run of the login, given as to support.run, and waits for the address it
-- prints. Returns the run, the address and its parameters.
local function start_run(args, options)
	local running = support.start(args, options)
	local address
	wait_until(function()
		address = running.stderr():match("(https://%S+)\n")
		return address or running.ended()
	end, 20)
	if address then
		return running, address, parameters(address:match("%?(.*)"))
	end
	local result = running.wait()
	error("no address on standard error: " .. result.stdout .. result.stderr)
end

local function start_login(box)
	return start_run({ "login" }, { env = box.env, exe = box.exe })
end

-- Plays the browser: asks for a path of the redirect address and returns the answer.
local function browse(redirect_uri, target)
	local client = assert(socket.connect("127.0.0.1", tonumber(redirect_uri:match(":(%d+)$"))))
	client:settimeout(10)
	assert(client:send("GET " .. target .. " HTTP/1.1\r\nHost: localhost\r\nAccept: text/html\r\n\r\n"))
	local answer = assert(client:receive("*a"))
	client:close()
	return answer
end

-- The whole login, with the site sending the browser back as it should.
local function login(box)
	local running, _, asked = start_login(box)
	browse(asked.redirect_uri, "/?code=code123&state=" .. asked.state)
	return running.wait(), asked
end

local function error_of(result)
	assert.are.equal(1, result.code, result.stdout .. result.stderr)
	return decode(result.stdout).error
end

local function assert_hidden(secrets, result, requests)
	local seen = { result.stdout, result.stderr }
	for _, request in ipairs(requests) do
		seen[#seen + 1] = request.arguments
	end
	for _, secret in ipairs(secrets) do
		for _, text in ipairs(seen) do
			assert.is_nil(text:find(secret, 1, true), "found " .. secret .. " in: " .. text)
		end
	end
end

local function mode_of(target)
	return lfs.attributes(target, "permissions")
end

local function names_in(folder)
	local names = {}
	for name in lfs.dir(folder) do
		if name ~= "." and name ~= ".." then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	return names
end

-- For the fake curl: what Ctrl-C in a terminal does while curl runs. It reaches the
-- tool, the shell in between and curl itself.
local interrupt = "kill -INT $(cut -d ' ' -f 4 /proc/$PPID/stat) $PPID; exit 130"

describe("pob-agent login", function()
	it("signs in through the browser and says when the token expires", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local before = os.time()
		local running, address, asked = start_login(box)

		assert.is_truthy(address:find("https://www.pathofexile.com/oauth/authorize?", 1, true), address)
		assert.are.equal("pob", asked.client_id)
		assert.are.equal("code", asked.response_type)
		assert.are.equal("account:profile account:leagues account:characters account:trade", asked.scope)
		assert.are.equal("S256", asked.code_challenge_method)
		assert.is_truthy(asked.redirect_uri:match("^http://localhost:4908[234]$"), asked.redirect_uri)

		local page = browse(asked.redirect_uri, "/?code=code%2F123&state=" .. asked.state)
		assert.is_truthy(page:match("^HTTP/1.1 200 OK\r\n"), page)

		local result = running.wait()
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = decode(result.stdout)
		assert.are.equal("valid", output.session)
		-- The site said 36000 seconds.
		local earliest = os.date("!%Y-%m-%dT%H:%M:%SZ", before + 36000)
		local latest = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + 36000)
		assert.is_true(earliest <= output.expiresAt and output.expiresAt <= latest, output.expiresAt)

		local requests = box.curl.requests()
		assert.are.equal(1, #requests)
		assert.are.equal("https://www.pathofexile.com/oauth/token", requests[1].options.url)
		assert.is_truthy(requests[1].options["user-agent"]:match("^Path of Building/"))
		local sent = parameters(requests[1].options["data-raw"])
		local verifier = sent.code_verifier
		sent.code_verifier = nil
		assert.are.same({
			client_id = "pob",
			grant_type = "authorization_code",
			code = "code/123",
			redirect_uri = asked.redirect_uri,
			scope = "account:profile account:leagues account:characters account:trade",
		}, sent)

		-- The challenge is the SHA-256 of the verifier, computed here by another program.
		assert.is_true(#verifier >= 43, verifier)
		local _, _, digest = utils.executeex("printf %s " .. support.quote(verifier) .. " | openssl dgst -sha256 -binary",
			true)
		local expected = mime.b64(digest):gsub("%+", "-"):gsub("/", "_"):gsub("=", "")
		assert.are.equal(expected, asked.code_challenge)
		assert_hidden({ access_token, refresh_token, verifier }, result, requests)
	end)

	it("picks a new verifier and a new state for each login", function()
		local seen = {}
		for _ = 1, 2 do
			local box = sandbox({ token_answer(access_token, refresh_token) })
			local _, asked = login(box)
			for _, name in ipairs({ "state", "code_challenge" }) do
				assert.is_true(#asked[name] >= 16, name)
				assert.is_nil(seen[asked[name]], name)
				seen[asked[name]] = true
			end
		end
	end)

	it("identifies itself as the PoB version of the submodule", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local root = support.temp_dir(on_cleanup)
		box.exe = support.fake_root(root)
		support.mkdir(root .. "/pob")
		for _, name in ipairs({ "src", "runtime" }) do
			support.shell("ln", "-s", support.root .. "/pob/" .. name, root .. "/pob/" .. name)
		end
		support.write(root .. "/pob/manifest.xml",
			'<?xml version="1.0"?>\n<PoBVersion>\n\t<Version number="0.28.1" />\n</PoBVersion>\n')

		assert.are.equal(0, login(box).code)
		assert.are.equal("Path of Building/0.28.1", box.curl.requests()[1].options["user-agent"])
	end)

	it("keeps waiting after requests that are not the answer of the site", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local running, _, asked = start_login(box)
		local silent = assert(socket.connect("127.0.0.1", tonumber(asked.redirect_uri:match("%d+$"))))
		silent:close()
		assert.is_truthy(browse(asked.redirect_uri, "/favicon.ico"):match("^HTTP/1.1 404 "))
		browse(asked.redirect_uri, "/?code=code123&state=" .. asked.state)
		assert.are.equal(0, running.wait().code)
	end)

	it("refuses an answer with the wrong state", function()
		for _, query in ipairs({ "code=code123&state=other", "code=code123", "error=access_denied&state=other" }) do
			local box = sandbox()
			local running, _, asked = start_login(box)
			browse(asked.redirect_uri, "/?" .. query)
			local err = error_of(running.wait())
			assert.are.equal("state_mismatch", err.code)
			assert.is_truthy(err.message:find("wrong state", 1, true), err.message)
			assert.are.same({}, box.curl.requests())
		end
	end)

	it("reports a refused authorization with the site's reason", function()
		local box = sandbox()
		local running, _, asked = start_login(box)
		browse(asked.redirect_uri, "/?error=access_denied&error_description=The+user%20said+no&state=" .. asked.state)
		local err = error_of(running.wait())
		assert.are.equal("authorization_refused", err.code)
		assert.is_truthy(err.message:find("access_denied: The user said no", 1, true), err.message)
		assert.are.same({}, box.curl.requests())
	end)

	it("uses the next port when one is taken and fails when none is free", function()
		local function take(port)
			local server = assert(socket.tcp4())
			server:setoption("reuseaddr", true)
			assert(server:bind("127.0.0.1", port))
			assert(server:listen(1))
			on_cleanup(function()
				server:close()
			end)
		end

		take(ports[1])
		take(ports[2])
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local result, asked = login(box)
		assert.are.equal(0, result.code, result.stdout)
		assert.are.equal("http://localhost:49084", asked.redirect_uri)

		take(ports[3])
		local err = error_of(support.run({ "login" }, { env = box.env, timeout = "10" }))
		assert.are.equal("no_callback_port", err.code)
		assert.is_truthy(err.message:find("49082, 49083, 49084", 1, true), err.message)
	end)

	it("gives up when the browser does not come back in time", function()
		local err = run_script(sandbox(), login_script(1)).error
		assert.are.equal("login_timeout", err.code)
		assert.is_truthy(err.message:find("within 1 seconds", 1, true), err.message)
	end)

	it("keeps to the time limit when a connection sends its request slowly", function()
		local running, _, asked = start_run(script_run(sandbox(), login_script(2)))
		local started = socket.gettime()
		-- Near the end, so that the time given to one connection goes past the limit.
		socket.sleep(1.5)
		local client = assert(socket.connect("127.0.0.1", tonumber(asked.redirect_uri:match("%d+$"))))
		on_cleanup(function()
			client:close()
		end)
		client:send("GET / HTTP/1.1\r\n")
		repeat
			socket.sleep(0.1)
			client:send("X-Slow: 1\r\n")
		until running.ended() or socket.gettime() > started + 10
		assert.is_true(socket.gettime() < started + 3)
		assert.are.equal("login_timeout", decode(running.wait().stdout).error.code)
	end)

	it("stops at the first Ctrl-C while it waits for the browser", function()
		local box = sandbox()
		local pid_file = box.home .. "/pid"
		local running = start_run({ "-c", 'echo $$ >"$0"; exec "$@"', pid_file, support.exe, "login" },
			{ exe = "sh", env = box.env })
		-- Time to reach the wait.
		socket.sleep(0.3)
		local pid = support.read(pid_file):gsub("%s", "")
		support.shell("kill", "-INT", pid)
		local stopped = wait_until(running.ended, 5)
		if not stopped then
			support.shell("kill", "-KILL", pid)
		end
		assert.are_not.equal(0, running.wait().code)
		assert.is_true(stopped)
	end)

	it("leaves nothing behind when it is interrupted while curl runs", function()
		local box = sandbox({ { before = interrupt } })
		box.env.TMPDIR = box.home .. "/tmp"
		support.mkdir(box.env.TMPDIR)
		local result = login(box)
		assert.are_not.equal(0, result.code)
		assert.is_truthy(result.stderr:find("interrupted", 1, true), result.stderr)
		assert.are.equal(1, #box.curl.requests())
		assert.are.same({ "lock" }, names_in(box.config))
		assert.are.same({}, names_in(box.env.TMPDIR))
	end)

	it("keeps what PoB's library prints out of standard output", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local root = support.temp_dir(on_cleanup)
		box.exe = support.fake_root(root)
		support.mkdir(root .. "/pob/runtime/lua")
		support.shell("ln", "-s", support.root .. "/pob/src", root .. "/pob/src")
		support.write(root .. "/pob/runtime/lua/sha2.lua",
			'print("from the library")\n' .. support.read(support.root .. "/pob/runtime/lua/sha2.lua"))

		local result = login(box)
		assert.are.equal("valid", decode(result.stdout).session)
		assert.is_truthy(result.stderr:find("from the library", 1, true), result.stderr)
	end)

	it("fails when there is no home folder to keep the token in", function()
		for _, home in ipairs({ { "HOME=" }, { "-u", "HOME" } }) do
			for _, args in ipairs({ { "login" }, { "login", "--status" } }) do
				local command = { unpack(home) }
				command[#command + 1] = support.exe
				for _, arg in ipairs(args) do
					command[#command + 1] = arg
				end
				local result = support.run(command, { exe = "env", timeout = "10" })
				local err = error_of(result)
				assert.are.equal("no_home", err.code)
				assert.is_truthy(err.message:find("HOME", 1, true), err.message)
				assert.are.equal("", result.stderr)
			end
		end
	end)

	it("reports what the system refuses to give it", function()
		local cases = {
			{ "no_random_source", "/dev/urandom", [[
				local open = io.open
				io.open = function(path, ...) -- the guard's
					if path == "/dev/urandom" then
						return nil, path .. ": Too many open files"
					end
					return open(path, ...)
				end
			]] },
			{ "no_callback_port", "Too many open files", [[
				require("socket").tcp4 = function()
					return nil, "Too many open files"
				end
			]] },
		}
		for _, case in ipairs(cases) do
			local err = run_script(sandbox(), case[3] .. login_script(1)).error
			assert.are.equal(case[1], err.code)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
		end
	end)

	it("does not follow a redirect with the secrets of the login", function()
		local box = sandbox({ { response = http_response(307, "") } })
		local err = error_of((login(box)))
		assert.is_truthy(err.message:find("Response code: 307", 1, true), err.message)
		assert.is_nil(box.curl.requests()[1].configuration:find("location", 1, true))
	end)

	it("stores the token where only the owner can read it", function()
		local box = sandbox({
			token_answer(access_token, refresh_token),
			token_answer("second-access", "second-refresh"),
		})
		-- A folder left open to others is closed before the token goes in.
		support.mkdir(box.config)
		support.shell("chmod", "755", box.config)

		assert.are.equal(0, login(box).code)
		assert.are.equal("rwx------", mode_of(box.config))
		assert.are.equal("rw-------", mode_of(box.config .. "/token.json"))
		assert.is_truthy(support.read(box.config .. "/token.json"):find(access_token, 1, true))
		local first = lfs.attributes(box.config .. "/token.json", "ino")

		-- Another file takes its place: the old one is never half-written.
		local old = assert(io.open(box.config .. "/token.json"))
		assert.are.equal(0, login(box).code)
		assert.is_truthy(old:read("*a"):find(access_token, 1, true))
		old:close()
		assert.are_not.equal(first, lfs.attributes(box.config .. "/token.json", "ino"))
		assert.are.equal("rw-------", mode_of(box.config .. "/token.json"))
		assert.is_truthy(support.read(box.config .. "/token.json"):find("second-access", 1, true))

		assert.are.same({ "lock", "token.json" }, names_in(box.config))
		assert.are.equal("rw-------", mode_of(box.config .. "/lock"))
	end)

	it("reports a folder it cannot store the token in before asking for one", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		support.write(box.home .. "/.config", "not a folder")
		local result = login(box)
		assert.are.equal("token_not_stored", error_of(result).code)
		assert.are.same({}, box.curl.requests())
	end)

	it("reports a failed exchange without showing a token", function()
		local leak = '{"access_token":"' .. access_token .. '","refresh_token":"' .. refresh_token .. '"'
		local cases = {
			{ { response = http_response(400, '{"error":"invalid_grant","error_description":"code123"}') },
				"Response code: 400 (invalid_grant)" },
			{ { response = http_response(500, leak .. "}") }, "Response code: 500" },
			{ { response = http_response(200, leak) }, "not the expected one" },
			{ { response = http_response(200, leak .. "}") }, "not the expected one" },
			{ { response = http_response(200, "") }, "No data returned" },
			{ { response = leak, exit = 18 }, "exit code 18" },
			{ { exit = 6 }, "could not resolve the host" },
			{ { exit = 127 }, "curl is not installed" },
		}
		for _, case in ipairs(cases) do
			local box = sandbox({ case[1] })
			local result = login(box)
			local err = error_of(result)
			assert.are.equal("token_request_failed", err.code)
			assert.is_truthy(err.message:find(case[2], 1, true), err.message)
			assert_hidden({ access_token, refresh_token, "code123" }, result, box.curl.requests())
			assert.are.same({ "lock" }, names_in(box.config))
		end
	end)

	it("reports a shell that dies while curl runs", function()
		local leak = '{"access_token":"' .. access_token .. '"}'
		local box = sandbox({ { before = "kill -9 $PPID", response = http_response(200, leak) } })
		local result = login(box)
		local err = error_of(result)
		assert.are.equal("token_request_failed", err.code)
		assert.is_truthy(err.message:find("cannot run curl", 1, true), err.message)
		assert_hidden({ access_token }, result, box.curl.requests())
	end)

	it("exits 2 on wrong usage", function()
		local usage = "; usage: pob-agent login [--status]"
		local cases = {
			{ { "login", "now" }, "unexpected argument 'now'" },
			{ { "login", "--" }, "unknown option '--'" },
			{ { "login", "--timeout", "1" }, "unknown option '--timeout'" },
		}
		for _, case in ipairs(cases) do
			local result = support.run(case[1], { env = sandbox().env, timeout = "10" })
			assert.are.equal(2, result.code, result.stdout)
			assert.are.same({ code = "usage", message = case[2] .. usage }, decode(result.stdout).error)
		end
	end)
end)

-- Leaves in the home folder a session that ends in the given number of seconds.
local function sign_in(box, seconds)
	support.mkdir(box.config)
	support.write(box.config .. "/token.json", string.format(
		'{"accessToken":"%s","refreshToken":"%s","expiresAt":%d}', access_token, refresh_token, os.time() + seconds))
end

describe("pob-agent login --status", function()
	local function status(box)
		local result = support.run({ "login", "--status" }, { env = box.env })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		assert_hidden({ access_token, refresh_token }, result, {})
		assert.are.same({}, box.curl.requests())
		return decode(result.stdout)
	end

	it("tells a valid session from an expired one and from none", function()
		local box = sandbox()
		assert.are.same({ session = "none" }, status(box))

		sign_in(box, 3600)
		local valid = status(box)
		assert.are.equal("valid", valid.session)
		assert.is_truthy(valid.expiresAt:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$"), valid.expiresAt)

		sign_in(box, -10)
		assert.are.equal("expired", status(box).session)

		support.write(box.config .. "/token.json", "{ broken")
		assert.are.same({ session = "none" }, status(box))
	end)

	it("sees the session of a login", function()
		local box = sandbox({ token_answer(access_token, refresh_token) })
		local signed_in = decode(login(box).stdout)
		local result = support.run({ "login", "--status" }, { env = box.env })
		assert.are.same(signed_in, decode(result.stdout))
	end)
end)

-- No command searches yet, so this talks to the module the search will use.
describe("the token for the search", function()
	local ask_script = 'reply(require("session").token(require("http").downloader("Path of Building/test")))'

	local function ask(box)
		local answer = run_script(box, ask_script)
		return { token = answer.value, error = answer.error }
	end

	it("is the stored one while it is valid", function()
		local box = sandbox()
		sign_in(box, 3600)
		assert.are.same({ token = access_token }, ask(box))
		assert.are.same({}, box.curl.requests())
	end)

	it("is renewed when it has expired, and the new refresh token is stored", function()
		local box = sandbox({
			token_answer("second-access", "second-refresh"),
			token_answer("third-access", "third-refresh"),
		})
		sign_in(box, -10)
		assert.are.same({ token = "second-access" }, ask(box))
		assert.are.same({ token = "second-access" }, ask(box))

		local requests = box.curl.requests()
		assert.are.equal(1, #requests)
		assert.are.equal("https://www.pathofexile.com/oauth/token", requests[1].options.url)
		assert.are.same({ client_id = "pob", grant_type = "refresh_token", refresh_token = refresh_token },
			parameters(requests[1].options["data-raw"]))
		assert.is_nil(requests[1].arguments:find(refresh_token, 1, true))
		assert.are.equal("rw-------", mode_of(box.config .. "/token.json"))

		-- The next renewal uses the refresh token this one brought.
		local stored = support.read(box.config .. "/token.json")
		support.write(box.config .. "/token.json", (stored:gsub('"expiresAt":%d+', '"expiresAt":1')))
		assert.are.same({ token = "third-access" }, ask(box))
		assert.are.equal("second-refresh", parameters(box.curl.requests()[2].options["data-raw"]).refresh_token)
	end)

	it("asks for a login when there is no session or its renewal is refused", function()
		local box = sandbox({ { response = http_response(400, '{"error":"invalid_grant"}') } })
		local none = ask(box).error
		assert.are.equal("login_required", none.code)
		assert.is_truthy(none.message:find("pob-agent login", 1, true), none.message)

		sign_in(box, -10)
		local refused = ask(box).error
		assert.are.equal("login_required", refused.code)
		assert.is_truthy(refused.message:find("pob-agent login", 1, true), refused.message)
	end)

	it("is the one another process is renewing at the same time", function()
		-- The site takes a refresh token only once.
		local slow = token_answer("second-access", "second-refresh")
		slow.before = "sleep 1"
		local box = sandbox({ slow, { response = http_response(400, '{"error":"invalid_grant"}') } })
		sign_in(box, -10)
		local first = support.start(script_run(box, ask_script))
		assert.is_true(wait_until(function()
			return #box.curl.requests() > 0
		end, 20))

		assert.are.same({ token = "second-access" }, ask(box))
		assert.are.equal("second-access", decode(first.wait().stdout).value)
		assert.are.equal(1, #box.curl.requests())
	end)

	it("is waited for only while another process may bring it", function()
		-- The system's reason for not giving the lock, and whether waiting may help.
		local cases = { { "Resource temporarily unavailable", true }, { "No locks available", false } }
		for _, case in ipairs(cases) do
			local box = sandbox()
			sign_in(box, -10)
			local result = support.run(script_run(box, [[
				local socket = require("socket")
				local now = 0
				socket.gettime = function()
					return now
				end
				socket.sleep = function(seconds)
					now = now + seconds
				end
				require("lfs").lock = function()
					return nil, "]] .. case[1] .. [["
				end
			]] .. ask_script .. "\nio.stderr:write(now)"))
			local err = decode(result.stdout).error
			assert.are.equal("token_not_stored", err.code)
			assert.is_truthy(err.message:find(case[1], 1, true), err.message)
			-- A request to the site may take a minute.
			assert.are.equal(case[2], tonumber(result.stderr) > 60, result.stderr)
			assert.are.same({}, box.curl.requests())
		end
	end)

	it("keeps the old session when there is no room for a new one", function()
		local box = sandbox({ token_answer("second-access", "second-refresh") })
		sign_in(box, -10)
		local before = support.read(box.config .. "/token.json")
		local err = run_script(box, [[
			local guard = require("guard")
			local open = guard.open_for_writing
			guard.open_for_writing = function(path, ...)
				return open(path:find("/token%.") and "/dev/full" or path, ...)
			end
		]] .. ask_script).error
		assert.are.equal("token_not_stored", err.code)
		assert.is_truthy(err.message:find("No space left on device", 1, true), err.message)
		-- Asking the site would have ended the old one.
		assert.are.same({}, box.curl.requests())
		assert.are.equal(before, support.read(box.config .. "/token.json"))
		assert.are.same({ "lock", "token.json" }, names_in(box.config))
	end)

	it("does not ask for a login when the site cannot be reached", function()
		local box = sandbox({ { exit = 6 } })
		sign_in(box, -10)
		local err = ask(box).error
		assert.are.equal("token_request_failed", err.code)
		assert.is_truthy(err.message:find("could not resolve the host", 1, true), err.message)
	end)
end)

describe("the transport", function()
	-- Sends one request. `params` is Lua text.
	local function download(box, address, params)
		return run_script(box, 'local response, err = require("http").downloader("test")("' .. address .. '", '
			.. params .. ')\nreply(response, err)')
	end

	it("gets a page with the headers it is given", function()
		local box = sandbox({ { response = http_response(200, '{"result":[]}') } })
		local answer = download(box, "https://www.pathofexile.com/api/trade2/fetch/1",
			'{ header = "Content-Type: application/json\\nAuthorization: Bearer ' .. access_token .. '" }')
		assert.is_nil(answer.error)
		assert.are.equal('{"result":[]}', answer.value.body)
		assert.are.equal(http_response(200, ""), answer.value.header)
		local request = box.curl.requests()[1]
		assert.is_truthy(request.configuration:find('header = "Content-Type: application/json"\n', 1, true))
		assert.is_truthy(request.configuration:find('header = "Authorization: Bearer ' .. access_token .. '"\n', 1, true))
		assert.is_nil(request.options["data-raw"])
		assert.is_nil(request.arguments:find(access_token, 1, true))
	end)

	it("posts a body with the headers it is given", function()
		local box = sandbox({ { response = http_response(200, "{}") } })
		local answer = download(box, "https://www.pathofexile.com/api/trade2/search/poe2/League",
			[[{ header = "Content-Type: application/json", body = '{"query":{}}' }]])
		assert.is_nil(answer.error)
		local options = box.curl.requests()[1].options
		assert.are.equal("Content-Type: application/json", options.header)
		assert.are.equal('{"query":{}}', options["data-raw"])
	end)

	it("gets a page of another site only when it sends nothing of the session", function()
		local address = "https://web.poecdn.com/api/currency-exchange"
		for _, params in ipairs({ "nil", "{}" }) do
			local box = sandbox({ { response = http_response(200, "{}") } })
			assert.are.equal("{}", download(box, address, params).value.body)
			assert.are.equal(address, box.curl.requests()[1].options.url)
		end
		local box = sandbox({ { response = http_response(200, "{}") } })
		local err = download(box, address, '{ header = "Authorization: Bearer secret" }').error
		assert.is_truthy(err and err:find("not an address of the trade site", 1, true), err)
		assert.are.same({}, box.curl.requests())
	end)

	it("sends no body to another site", function()
		for _, address in ipairs({
			"https://example.com/oauth/token",
			"https://www.pathofexile.com.example.com/oauth/token",
			"https://www.pathofexile.com@example.com/oauth/token",
			"http://www.pathofexile.com/oauth/token",
		}) do
			local box = sandbox({ token_answer(access_token, refresh_token) })
			local err = run_script(box, 'reply(nil, (select(2, require("http").downloader("test")("' .. address
				.. '", { body = "refresh_token=secret" }))))').error
			assert.is_truthy(err and err:find("not an address of the trade site", 1, true), err)
			assert.are.same({}, box.curl.requests())
		end
	end)

	-- Asks for a page after a script that breaks something. Returns the error.
	local function ask_after(box, lines)
		return run_script(box, lines .. [[
			local download = require("http").downloader("test")
			reply(nil, (select(2, download("https://www.pathofexile.com/oauth/token", { body = "" }))))
		]]).error
	end

	it("reports a pipe it cannot make or write to and leaves nothing behind", function()
		local cases = {
			{ "Too many open files", [[
				require("guard").open_for_writing = function()
					return nil, "Too many open files"
				end
			]] },
			{ "no pipes here", "", "#!/bin/sh\necho 'no pipes here' >&2\nexit 1\n" },
			{ "it ended with status 1 and no message", "", "#!/bin/sh\nexit 1\n" },
		}
		for _, case in ipairs(cases) do
			local box = sandbox()
			box.env.TMPDIR = box.home .. "/tmp"
			support.mkdir(box.env.TMPDIR)
			if case[3] then
				support.mkdir(box.home .. "/bin")
				support.write(box.home .. "/bin/mkfifo", case[3])
				support.shell("chmod", "+x", box.home .. "/bin/mkfifo")
				box.env.PATH = box.home .. "/bin:" .. box.env.PATH
			end
			assert.are.equal("cannot run curl: " .. case[1], ask_after(box, case[2]))
			-- Fails when the folder is not empty.
			assert.is_true(os.remove(box.env.TMPDIR))
		end
	end)

	it("reports that there is no room for temporary files", function()
		local err = ask_after(sandbox(), [[
			os.tmpname = function()
				error("unable to generate a unique filename")
			end
		]])
		assert.is_truthy(err:find("cannot run curl: .*unable to generate a unique filename"), err)
	end)
end)

describe("the guard", function()
	it("does not open PoB's Settings.xml for writing either", function()
		local box = sandbox()
		local settings = box.home .. "/Settings.xml"
		support.write(settings, "kept")
		local err = run_script(box, 'reply(nil, (select(2, require("guard").open_for_writing("' .. settings .. '"))))').error
		assert.is_truthy(err and err:find("refused", 1, true), err)
		assert.are.equal("kept", support.read(settings))
	end)
end)
