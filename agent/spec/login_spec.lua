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

-- Starts the login and waits for the address it prints. Returns the run, the
-- address and its parameters.
local function start_login(box, args)
	local running = support.start({ "login", unpack(args or {}) }, { env = box.env, exe = box.exe })
	local give_up = socket.gettime() + 20
	repeat
		local address = running.stderr():match("(https://%S+)\n")
		if address then
			return running, address, parameters(address:match("%?(.*)"))
		end
		socket.sleep(0.02)
	until running.ended() or socket.gettime() > give_up
	local result = running.wait()
	error("no address on standard error: " .. result.stdout .. result.stderr)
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
		local box = sandbox()
		local err = error_of(support.run({ "login", "--timeout", "1" }, { env = box.env, timeout = "10" }))
		assert.are.equal("login_timeout", err.code)
		assert.is_truthy(err.message:find("within 1 seconds", 1, true), err.message)
	end)

	it("keeps to the time limit when a connection sends its request slowly", function()
		local box = sandbox()
		local running, _, asked = start_login(box, { "--timeout", "3" })
		local started = socket.gettime()
		local client = assert(socket.connect("127.0.0.1", tonumber(asked.redirect_uri:match("%d+$"))))
		on_cleanup(function()
			client:close()
		end)
		client:send("GET / HTTP/1.1\r\n")
		repeat
			socket.sleep(0.2)
			client:send("X-Slow: 1\r\n")
		until running.ended() or socket.gettime() > started + 10
		assert.is_true(socket.gettime() < started + 6)
		assert.are.equal("login_timeout", error_of(running.wait()).code)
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

		local names = {}
		for name in lfs.dir(box.config) do
			names[#names + 1] = name
		end
		table.sort(names)
		assert.are.same({ ".", "..", "token.json" }, names)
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
			-- Nor is anything left in the folder.
			assert.is_true(os.remove(box.config))
		end
	end)

	it("exits 2 on wrong usage", function()
		local usage = "; usage: pob-agent login [--status | --timeout <seconds>]"
		local cases = {
			{ { "login", "now" }, "unexpected argument 'now'" },
			{ { "login", "--" }, "unknown option '--'" },
			{ { "login", "--timeout", "0" }, "'--timeout' is not a whole number of seconds: '0'" },
			{ { "login", "--timeout", "soon" }, "'--timeout' is not a whole number of seconds: 'soon'" },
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

-- No command searches yet, so this talks to the module the search will use, in a
-- process of its own with the guard on, as in the executable.
describe("the token for the search", function()
	local script = table.concat({
		'package.path = "' .. support.root .. '/agent/src/?.lua;" .. package.path',
		'require("guard").install()',
		'local token, err = require("session").token(require("http").downloader("Path of Building/test"))',
		'print(require("json").encode({ token = token, error = err }))',
	}, "\n")

	local function ask(box)
		local result = support.run({ "-e", script }, { exe = "luajit", env = box.env })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		return decode(result.stdout)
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

	it("is the one another process has just renewed when this renewal is refused", function()
		local box = sandbox()
		sign_in(box, 3600)
		os.rename(box.config .. "/token.json", box.home .. "/renewed")
		support.fake_curl(box.home .. "/../curl", { {
			before = "mv " .. support.quote(box.home .. "/renewed") .. " " .. support.quote(box.config .. "/token.json"),
			response = http_response(400, '{"error":"invalid_grant"}'),
		} })
		sign_in(box, -10)
		assert.are.same({ token = access_token }, ask(box))
		assert.are.equal(1, #box.curl.requests())
	end)

	it("does not ask for a login when the site cannot be reached", function()
		local box = sandbox({ { exit = 6 } })
		sign_in(box, -10)
		local err = ask(box).error
		assert.are.equal("token_request_failed", err.code)
		assert.is_truthy(err.message:find("could not resolve the host", 1, true), err.message)
	end)
end)
