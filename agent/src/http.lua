-- The one place that reaches the network, through the system's `curl`. Its options,
-- which may hold the token, go in on standard input: arguments show in the process list.
-- Loading socket also makes the process ignore SIGPIPE, so a `curl` that ends before
-- it reads its options is an error to report and not the end of this process.
require("socket")
local utils = require("pl.utils")
local finally = require("finally")
local guard = require("guard")
local shell = require("shell")
local platform = require("platform")
-- Loaded now: once PoB has started, its headless stubs answer nil to require("lcurl.safe").
local send_windows = platform.windows and require("http_lcurl")

local http = {}

-- The only site the tool sends the login and the token to, which PoB sends them to as
-- well. They go in the headers or in the body, so a request that has either goes nowhere
-- else.
local site = "https://www.pathofexile.com/"

local curl_failures = {
	[6] = "could not resolve the host",
	[7] = "could not connect",
	[28] = "timed out",
	[35] = "the TLS handshake failed",
	[60] = "could not verify the TLS certificate",
	[127] = "curl is not installed",
}

local escapes = { ["\\"] = "\\\\", ['"'] = '\\"', ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

-- The configuration file for one request, with what PoB sets for its own. Unlike PoB's,
-- it does not follow redirects: one may send the secrets of the request to another host.
local function configuration(user_agent, url, params)
	local lines = {
		"silent",
		"include",
		"compressed",
	}
	local function set(name, value)
		lines[#lines + 1] = name .. ' = "' .. value:gsub('[\\"\n\r\t]', escapes) .. '"'
	end
	set("proto", "=https")
	set("connect-timeout", "15")
	set("max-time", "60")
	set("user-agent", user_agent)
	set("url", url)
	for header in (params.header or ""):gmatch("[^\r\n]+") do
		set("header", header)
	end
	if params.body then
		set("data-raw", params.body)
	end
	return table.concat(lines, "\n") .. "\n"
end

-- What curl printed, as the headers and the body of the last answer: a proxy
-- puts others before it.
local function split(output)
	local header = ""
	while true do
		local block, rest = output:match("^(HTTP/[%d%.]+ .-\r?\n\r?\n)(.*)$")
		if not block then
			return { header = header, body = output, status = tonumber(header:match("^%S+ (%d+)")) }
		end
		header, output = block, rest
	end
end

-- Runs curl with its configuration going through the named pipe `fifo`. Returns what the
-- shell printed, or nil and why curl could not run.
local function run_through(fifo, config)
	-- curl's own messages are dropped, since they could quote its options. `-q` ignores
	-- the user's .curlrc, which could print the whole exchange.
	local process, process_err = io.popen("curl -q --config - <" .. utils.quote_arg(fifo)
		.. " 2>/dev/null; printf '\\n%s\\n' $?")
	if not process then
		return nil, process_err
	end
	local input, input_err = guard.open_for_writing(fifo)
	if input then
		input:write(config)
		input:close()
	else
		-- The shell waits for the other end of the pipe. This opens it, and removes the pipe
		-- before closing it, so that the shell ends even if it had not opened its own yet.
		local quoted = utils.quote_arg(fifo)
		utils.execute("rm -f -- " .. quoted .. " 3<>" .. quoted)
	end
	local printed = process:read("*a")
	process:close()
	return input and printed, input_err
end

-- Makes a folder with a named pipe, `config`, in it. Prints the folder.
local make_pipe = [[
	folder=$(mktemp -d) || exit 1
	mkfifo -m 600 "$folder/config" || { rmdir "$folder"; exit 1; }
	printf %s "$folder"
]]

-- Runs curl with the configuration on its standard input. Returns its `exit_code` and
-- its `output`, or nil and why it could not run. The configuration goes through a named
-- pipe, and so never to the disk.
local function run_curl(config)
	local folder, folder_err = shell.run(make_pipe)
	if not folder then
		return nil, folder_err
	end
	local fifo = folder .. "/config"
	local printed, err = finally(function()
		return run_through(fifo, config)
	end, function()
		os.remove(fifo)
		os.remove(folder)
	end)
	if not printed then
		return nil, err
	end
	local output, exit_code = printed:match("^(.*)\n(%d+)\n$")
	if not exit_code then
		return nil, "its shell ended before it"
	end
	return { exit_code = tonumber(exit_code), output = output }
end

local function no_response(message)
	return { header = "", body = "" }, message
end

-- Returns a function that sends a request. It takes the address and `params` of PoB's
-- launch:DownloadPage: `header`, with one header per line, and `body`, which makes it a
-- POST; both may be absent. Instead of calling back it returns what PoB's callback takes:
-- the response (`header`, `body` and also the HTTP `status`, nil when there was no answer)
-- and, when it failed, PoB's message for it.
function http.downloader(user_agent)
	return function(url, params)
		params = params or {}
		if (params.header or params.body) and url:sub(1, #site) ~= site then
			return no_response("refused to send the request: not an address of the trade site")
		end
		local run, run_err
		if platform.windows then
			run, run_err = send_windows(user_agent, url, params)
		else
			run, run_err = run_curl(configuration(user_agent, url, params))
		end
		if not run then
			return no_response("cannot run curl: " .. run_err)
		elseif run.exit_code ~= 0 then
			return no_response("curl failed with exit code " .. run.exit_code .. ": "
				.. (curl_failures[run.exit_code] or "see the exit codes in `man curl`"))
		end
		local response = split(run.output)
		if response.status ~= 200 then
			return response, "Response code: " .. (response.status or 0)
		elseif response.body == "" then
			return response, "No data returned"
		end
		return response
	end
end

return http
