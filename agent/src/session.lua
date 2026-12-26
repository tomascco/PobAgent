-- The session on the trade API: the login, the token's file and its renewal. Nothing
-- else reads that file, and no message from here holds a token.
local mime = require("mime")
local file = require("pl.file")
local utils = require("pl.utils")
local socket_url = require("socket.url")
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

local function token_folder()
	return (os.getenv("HOME") or "") .. "/.config/pob-agent"
end

local function token_path()
	return token_folder() .. "/token.json"
end

-- The stored tokens, or nil when there are none that can be used.
local function read_tokens()
	local text = file.read(token_path())
	local tokens = text and json.decode(text)
	if json.is_object(tokens) and type(tokens.accessToken) == "string"
		and type(tokens.refreshToken) == "string" and type(tokens.expiresAt) == "number" then
		return tokens
	end
	return nil
end

-- Replaces the token's file in one step: the renewal that brought these tokens ended
-- the previous ones, so a half-written file would lose the session.
local function store_tokens(tokens)
	local folder = token_folder()
	-- mktemp creates the file with mode 600.
	local script = 'umask 077; mkdir -p -- "$1" && chmod 700 -- "$1" && mktemp -- "$1/token.XXXXXX"'
	local ok, _, created, err = utils.executeex(utils.quote_arg({ "sh", "-c", script, "sh", folder }))
	if ok then
		local temporary = created:gsub("\n$", "")
		local output
		output, err = guard.open_for_writing(temporary)
		if output then
			ok, err = output:write(json.encode(tokens), "\n")
			local closed, close_err = output:close()
			if ok and not closed then
				ok, err = closed, close_err
			end
			if ok then
				ok, err = os.rename(temporary, token_path())
			end
			if ok then
				return true
			end
		end
		os.remove(temporary)
	end
	return failure("token_not_stored", "cannot store the token in " .. folder .. ": " .. tostring(err))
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

-- Asks the site for tokens and stores them. `fields` is a list of name and value pairs.
-- An error is `refused` when the site answered that the code or token is not valid.
local function request_tokens(download, fields)
	local form = {}
	for index, field in ipairs(fields) do
		form[index] = field[1] .. "=" .. socket_url.escape(field[2])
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
	local tokens = {
		accessToken = answer.access_token,
		refreshToken = answer.refresh_token,
		expiresAt = os.time() + math.floor(answer.expires_in),
	}
	local stored, store_err = store_tokens(tokens)
	if not stored then
		return nil, store_err
	end
	return tokens
end

local function base64url(bytes)
	return (mime.b64(bytes):gsub("[+/=]", { ["+"] = "-", ["/"] = "_", ["="] = "" }))
end

local function random_text()
	local source = assert(io.open("/dev/urandom", "rb"))
	local bytes = source:read(32)
	source:close()
	assert(bytes and #bytes == 32, "cannot read /dev/urandom")
	return base64url(bytes)
end

-- Signs in with the owner's account and describes the new session. `options` has:
-- `download`, from http.downloader(); `sha2`, PoB's library; `timeout`, the seconds to
-- wait for the browser; and `announce`, called with the address to open.
function session.login(options)
	local verifier, state = random_text(), random_text()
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

	local tokens, tokens_err = request_tokens(options.download, {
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
	local tokens = read_tokens()
	return tokens and describe(tokens) or { session = "none" }
end

-- The access token for a request to the trade API, renewed first when it has expired.
function session.token(download)
	local tokens = read_tokens()
	if not tokens then
		return failure("login_required", "there is no session on the trade site; run `pob-agent login`")
	elseif is_expired(tokens) then
		local err
		tokens, err = request_tokens(download, {
			{ "client_id", client_id },
			{ "grant_type", "refresh_token" },
			{ "refresh_token", tokens.refreshToken },
		})
		if not tokens then
			if err.refused then
				return failure("login_required", "the site refused to renew the session; run `pob-agent login`")
			end
			return nil, err
		end
	end
	return tokens.accessToken
end

return session
