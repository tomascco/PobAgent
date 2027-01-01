-- Sends a request with PoB's own lcurl, in this process: the token never shows in a
-- process list and never goes to the disk.
local curl = require("lcurl.safe")

-- Returns `exit_code` (libcurl's error number) and `output` (the headers and the body, as
-- `curl --include` prints them), or nil and why it could not run. Like the command line of
-- the Linux version, it does not follow redirects.
return function(user_agent, url, params)
	local easy, create_err = curl.easy()
	if not easy then
		return nil, tostring(create_err)
	end
	local chunks = {}
	local function collect(chunk)
		chunks[#chunks + 1] = chunk
		return true
	end
	local headers = {}
	for header in (params.header or ""):gmatch("[^\r\n]+") do
		headers[#headers + 1] = header
	end
	local options = {
		url = url,
		useragent = user_agent,
		accept_encoding = "",
		connecttimeout = 15,
		timeout = 60,
		followlocation = false,
		protocols = curl.PROTO_HTTPS,
		-- The default, said here because the token depends on it.
		ssl_verifypeer = true,
		ssl_verifyhost = 2,
		headerfunction = collect,
		writefunction = collect,
	}
	if #headers > 0 then
		options.httpheader = headers
	end
	if params.body then
		options.postfields = params.body
	end
	local ok, err = easy:setopt(options)
	if ok then
		ok, err = easy:perform()
	end
	easy:close()
	if ok then
		return { exit_code = 0, output = table.concat(chunks) }
	end
	local number = err and err.no and err:no()
	if not number then
		return nil, tostring(err)
	end
	return { exit_code = number, output = table.concat(chunks) }
end
