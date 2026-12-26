-- The session on the trade API: the login, the token's file and its renewal. Nothing
-- else reads that file, and no message from here holds a token.
local mime = require("mime")
local file = require("pl.file")
local url = require("pl.url")
local utils = require("pl.utils")
local callback = require("callback")
local guard = require("guard")
local json = require("json")

local session = {}

-- What PoB uses in its own login (Classes/PoEAPI.lua).
local authorize_url = "https://www.pathofexile.com/oauth/authorize"
local token_url = "https://www.pathofexile.com/oauth/token"
local client_id = "pob"
local scopes = { "account:profile", "account:leagues", "account:characters", "account:trade" }

-- A token this close to its end, in seconds, counts as expired, so that it lasts for
-- the search that asks for it.
local expiry_margin = 60

local function failure(code, message)
	return nil, { code = code, message = message }
end

-- Where the token is kept. The functions below take it as `folder`.
local function token_folder()
	local home = os.getenv("HOME")
	if not home or home == "" then
		return failure("no_home", "HOME is not set, so there is no folder for the session on the trade site")
	end
	return home .. "/.config/pob-agent"
end

local function token_path(folder)
	return folder .. "/token.json"
end

-- The stored tokens, or nil when there are none that can be used.
local function read_tokens(folder)
	local text = file.read(token_path(folder))
	local tokens = text and json.decode(text)
	if json.is_object(tokens) and type(tokens.accessToken) == "string"
		and type(tokens.refreshToken) == "string" and type(tokens.expiresAt) == "number" then
		return tokens
	end
	return nil
end

local function not_stored(folder, err)
	return failure("token_not_stored", "cannot store the token in " .. folder .. ": " .. tostring(err))
end

-- Creates the file that will replace the token's, readable only by the owner. Returns
-- its path.
local function create_token_file(folder)
	-- mktemp creates the file with mode 600.
	local script = 'umask 077; mkdir -p -- "$1" && chmod 700 -- "$1" && mktemp -- "$1/token.XXXXXX"'
	local ok, _, created, err = utils.executeex(utils.quote_arg({ "sh", "-c", script, "sh", folder }))
	if not ok then
		return not_stored(folder, err)
	end
	return (created:gsub("\n$", ""))
end

local function write_file(path, text)
	local output, err = guard.open_for_writing(path)
	if not output then
		return nil, err
	end
	local written, write_err = output:write(text)
	local closed, close_err = output:close()
	return written and closed, write_err or close_err
end

-- Writes the tokens to the file from create_token_file() and puts it in place of the
-- token's in one step, so that there is never a half-written one.
local function store_tokens(folder, created, tokens)
	local ok, err = write_file(created, json.encode(tokens) .. "\n")
	if ok then
		ok, err = os.rename(created, token_path(folder))
	end
	if not ok then
		return not_stored(folder, err)
	end
	return true
end

local function is_expired(tokens)
	return tokens.expiresAt <= os.time() + expiry_margin
end

local function describe(tokens)
	return {
		session = is_expired(tokens) and "expired" or "valid",
		expiresAt = os.date("!%Y-%m-%dT%H:%M:%SZ", tokens.expiresAt),
	}
end

-- The error code of an OAuth answer, such as invalid_grant. Nothing else of a failed
-- answer is shown.
local function oauth_error(body)
	local answer = json.decode(body)
	local code = json.is_object(answer) and answer.error
	return type(code) == "string" and code:match("^[%l_]+$")
end

-- Asks the site for tokens. `fields` is a list of name and value pairs. An error is
-- `refused` when the site answered that the code or the token is not valid.
local function fetch_tokens(download, fields)
	local form = {}
	for index, field in ipairs(fields) do
		form[index] = field[1] .. "=" .. url.quote(field[2])
	end
	local response, download_err = download(token_url, { body = table.concat(form, "&") })
	if download_err then
		local reason = oauth_error(response.body)
		return nil, {
			code = "token_request_failed",
			message = "the site gave no token: " .. download_err .. (reason and " (" .. reason .. ")" or ""),
			refused = response.status == 400 or response.status == 401,
		}
	end
	local answer = json.decode(response.body)
	if not json.is_object(answer) or type(answer.access_token) ~= "string"
		or type(answer.refresh_token) ~= "string" or type(answer.expires_in) ~= "number" then
		return failure("token_request_failed", "the site gave no token: its answer is not the expected one")
	end
	return {
		accessToken = answer.access_token,
		refreshToken = answer.refresh_token,
		expiresAt = os.time() + math.floor(answer.expires_in),
	}
end

-- Asks the site for tokens and stores them. The file is created first: the answer to a
-- renewal ends the previous tokens, so a folder that cannot be written to must show
-- before it.
local function fetch_and_store_tokens(folder, download, fields)
	local created, create_err = create_token_file(folder)
	if not created then
		return nil, create_err
	end
	local tokens, err = fetch_tokens(download, fields)
	if tokens then
		local stored
		stored, err = store_tokens(folder, created, tokens)
		if stored then
			return tokens
		end
	end
	os.remove(created)
	return nil, err
end

local function base64url(bytes)
	return (mime.b64(bytes):gsub("[+/=]", { ["+"] = "-", ["/"] = "_", ["="] = "" }))
end

-- Two texts nobody can guess, for the verifier and the state.
local function random_texts()
	local source, err = io.open("/dev/urandom", "rb")
	local bytes
	if source then
		bytes, err = source:read(64)
		source:close()
	end
	if not bytes or #bytes < 64 then
		return failure("no_random_source", "cannot read the system's random source: "
			.. (err or "/dev/urandom gave too little"))
	end
	return { base64url(bytes:sub(1, 32)), base64url(bytes:sub(33)) }
end

-- Signs in with the owner's account and describes the new session. `options` has:
-- `download`, from http.downloader(); `sha2`, PoB's library; `timeout`, the seconds to
-- wait for the browser; and `announce`, called with the address to open.
function session.login(options)
	local folder, folder_err = token_folder()
	if not folder then
		return nil, folder_err
	end
	local texts, random_err = random_texts()
	if not texts then
		return nil, random_err
	end
	local verifier, state = texts[1], texts[2]
	local challenge = base64url(options.sha2.hex_to_bin(options.sha2.sha256(verifier)))

	local listener, listen_err = callback.listen()
	if not listener then
		return nil, listen_err
	end
	options.announce(authorize_url .. "?client_id=" .. client_id .. "&response_type=code&scope="
		.. table.concat(scopes, "%20") .. "&state=" .. state .. "&code_challenge=" .. challenge
		.. "&code_challenge_method=S256&redirect_uri=" .. listener.redirect_uri)
	local code, code_err = listener.wait_for_code(state, options.timeout)
	listener.close()
	if not code then
		return nil, code_err
	end

	local tokens, tokens_err = fetch_and_store_tokens(folder, options.download, {
		{ "client_id", client_id },
		{ "grant_type", "authorization_code" },
		{ "code", code },
		{ "redirect_uri", listener.redirect_uri },
		{ "scope", table.concat(scopes, " ") },
		{ "code_verifier", verifier },
	})
	if not tokens then
		return nil, tokens_err
	end
	return describe(tokens)
end

-- Describes the stored session as login() does, without the network. An expired one is
-- renewed by the next token(), which fails if the site refuses.
function session.status()
	local folder, folder_err = token_folder()
	if not folder then
		return nil, folder_err
	end
	local tokens = read_tokens(folder)
	return tokens and describe(tokens) or { session = "none" }
end

-- The access token for a request to the trade API, renewed first when it has expired.
function session.token(download)
	local folder, folder_err = token_folder()
	if not folder then
		return nil, folder_err
	end
	local tokens = read_tokens(folder)
	if not tokens then
		return failure("login_required", "there is no session on the trade site; run `pob-agent login`")
	elseif is_expired(tokens) then
		local renewed, err = fetch_and_store_tokens(folder, download, {
			{ "client_id", client_id },
			{ "grant_type", "refresh_token" },
			{ "refresh_token", tokens.refreshToken },
		})
		if not renewed and err.refused then
			-- Another pob-agent may have renewed the session at the same time, which ends
			-- the refresh token used here.
			renewed = read_tokens(folder)
			if not renewed or is_expired(renewed) then
				return failure("login_required", "the site refused to renew the session; run `pob-agent login`")
			end
		elseif not renewed then
			return nil, err
		end
		tokens = renewed
	end
	return tokens.accessToken
end

return session
