-- The one place that reaches the network, through the system's `curl`. Its options,
-- which may hold the token, go in on standard input: arguments show in the process list.
-- Loading socket also makes the process ignore SIGPIPE, so a `curl` that ends before
-- it reads its options is an error to report and not the end of this process.
require("socket")
local utils = require("pl.utils")
local guard = require("guard")

local http = {}

local curl_failures = {
	[6] = "could not resolve the host",
	[7] = "could not connect",
	[28] = "timed out",
	[35] = "the TLS handshake failed",
	[60] = "could not verify the TLS certificate",
	[127] = "curl is not installed",
}

local escapes = { ["\\"] = "\\\\", ['"'] = '\\"', ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

-- The configuration file for one request, with what PoB sets for its own.
local function configuration(user_agent, url, params)
	local lines = {
		"silent",
		"include",
		"compressed",
	}
	if not params.body then
		-- Only for a GET: a redirect may send the body of a POST, and the secrets of the
		-- login in it, to another host.
		lines[#lines + 1] = "location"
	end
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

-- What curl printed, as the headers and the body of the last answer: a proxy or a
-- redirect puts others before it.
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

-- Runs curl with the configuration on its standard input. Returns its exit code and
-- what it printed, or nil and why it could not run. The configuration goes through a
-- named pipe, and so never to the disk.
local function run_curl(config)
	local ok, _, folder, err = utils.executeex(
		'folder=$(mktemp -d) && mkfifo -m 600 "$folder/config" && printf %s "$folder"')
	if not ok then
		return nil, err
	end
	local fifo = folder .. "/config"
	-- curl's own messages are dropped, since they could quote its options. `-q` ignores
	-- the user's .curlrc, which could print the whole exchange.
	local process = assert(io.popen("curl -q --config - <" .. utils.quote_arg(fifo)
		.. " 2>/dev/null; printf '\\n%s\\n' $?"))
	local input = assert(guard.open_for_writing(fifo))
	input:write(config)
	input:close()
	local output = process:read("*a")
	process:close()
	os.remove(fifo)
	os.remove(folder)
	local printed, exit_code = output:match("^(.*)\n(%d+)\n$")
	return tonumber(exit_code), printed
end

-- Returns a function that downloads a page. It takes and answers what PoB's
-- launch:DownloadPage does: `params` may have a `header`, with one header per line, and
-- a `body`, which makes it a POST. Returns the response (`header`, `body` and the HTTP
-- `status`, nil when there was no answer) and, when it failed, PoB's message for it.
function http.downloader(user_agent)
	return function(url, params)
		local exit_code, printed = run_curl(configuration(user_agent, url, params or {}))
		if not exit_code then
			return { header = "", body = "" }, "cannot run curl: " .. printed
		elseif exit_code ~= 0 then
			return { header = "", body = "" }, "curl failed with exit code " .. exit_code .. ": "
				.. (curl_failures[exit_code] or "see the exit codes in `man curl`")
		end
		local response = split(printed)
		if response.status ~= 200 then
			return response, "Response code: " .. (response.status or 0)
		elseif response.body == "" then
			return response, "No data returned"
		end
		return response
	end
end

return http
