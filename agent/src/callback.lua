-- The local server the browser is sent back to at the end of the login, as in PoB's
-- LaunchServer.lua.
local socket = require("socket")
local url = require("pl.url")
local platform = require("platform")

local callback = {}

-- The ports the site accepts for PoB's client id.
local ports = { 49082, 49083, 49084 }

-- How long a connection may take to send its request, in seconds. Browsers also open
-- connections they never use.
local request_timeout = 2

-- The longest wait for a connection without going back to Lua, in seconds. Ctrl-C has no
-- effect before that, because the socket library goes on waiting after a signal.
local longest_wait = 0.5

local function failure(code, message)
	return nil, { code = code, message = message }
end

local function answer(client, status, text)
	local page = "<!DOCTYPE html>\n<title>pob-agent</title>\n<p>" .. text .. "</p>\n"
	client:send("HTTP/1.1 " .. status .. "\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: "
		.. #page .. "\r\nConnection: close\r\n\r\n" .. page)
end

-- The parameters of the request on a connection, empty when it is not a request for a
-- page. Takes no longer than request_timeout and never goes past the deadline, however
-- slowly the lines come.
local function read_request(client, deadline)
	local give_up = math.min(socket.gettime() + request_timeout, deadline)
	local function next_line()
		client:settimeout(math.max(0, give_up - socket.gettime()), "t")
		return client:receive("*l")
	end
	local parameters = {}
	local target = (next_line() or ""):match("^GET (%S+) HTTP/")
	if not target then
		return parameters
	end
	-- Closing with headers still unread would reset the connection before the browser
	-- shows the page.
	repeat
		local line = next_line()
	until not line or line == ""
	for name, value in (target:match("%?([^#]*)") or ""):gmatch("([^&=]+)=([^&]+)") do
		parameters[url.unquote(name)] = url.unquote(value)
	end
	return parameters
end

-- Decides the login by one request. Returns nothing when the request is not about it.
local function decide(client, expected_state, deadline)
	local parameters = read_request(client, deadline)
	if not parameters.error and not parameters.code then
		answer(client, "404 Not Found", "Nothing here.")
		return nil
	elseif parameters.state ~= expected_state then
		answer(client, "400 Bad Request", "This page does not belong to the login in progress.")
		return failure("state_mismatch", "the browser came back with the wrong state, so the answer may not be"
			.. " from this login; run `pob-agent login` again")
	elseif parameters.error then
		answer(client, "200 OK", "The authorization was refused. You can close this page.")
		local reason = parameters.error
		if parameters.error_description then
			reason = reason .. ": " .. parameters.error_description
		end
		return failure("authorization_refused", "the site refused the authorization: " .. reason)
	end
	answer(client, "200 OK", "Authorization received. You can close this page and go back to pob-agent.")
	return parameters.code
end

-- The listening socket and its port, or nil and why there is none.
local function bind()
	for _, port in ipairs(ports) do
		local server, err = socket.tcp4()
		if not server then
			return nil, "cannot open a socket for the browser to come back to: " .. tostring(err)
		end
		-- Without it a port stays taken for a minute after a login. On Linux it does not
		-- let two programs listen on the same port.
		-- On Windows it would, so there the socket asks for the port alone.
		if platform.windows then
			require("winapi").take_port_alone(server:getfd())
		else
			server:setoption("reuseaddr", true)
		end
		if server:bind("127.0.0.1", port) and server:listen(8) then
			return server, port
		end
		server:close()
	end
	return nil, "no free port for the browser to come back to; the login needs one of "
		.. table.concat(ports, ", ") .. " on localhost, so close the program that is using them"
end

-- Starts to listen. The result has the address to send the browser back to
-- (`redirect_uri`), `wait_for_code(state, seconds)`, which returns the authorization
-- code, and `close()`.
function callback.listen()
	local server, port_or_err = bind()
	if not server then
		return failure("no_callback_port", port_or_err)
	end

	local listener = { redirect_uri = "http://localhost:" .. port_or_err }

	function listener.wait_for_code(state, seconds)
		local deadline = socket.gettime() + seconds
		repeat
			server:settimeout(math.min(longest_wait, math.max(0, deadline - socket.gettime())))
			local client = server:accept()
			if client then
				local code, err = decide(client, state, deadline)
				client:close()
				if code or err then
					return code, err
				end
			end
		until socket.gettime() >= deadline
		return failure("login_timeout", "the browser did not come back within " .. seconds
			.. " seconds; run `pob-agent login` again")
	end

	function listener.close()
		server:close()
	end

	return listener
end

return callback
