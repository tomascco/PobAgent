-- The session on the trade API: the login, the token's file and its renewal. Nothing
-- else reads that file, and no message from here holds a token.
local lfs = require("lfs")
local mime = require("mime")
local socket = require("socket")
local file = require("pl.file")
local url = require("pl.url")
local callback = require("callback")
local finally = require("finally")
local guard = require("guard")
local json = require("json")
local shell = require("shell")
local platform = require("platform")

local session = {}

-- What PoB uses in its own login (Classes/PoEAPI.lua).
local authorize_url = "https://www.pathofexile.com/oauth/authorize"
local token_url = "https://www.pathofexile.com/oauth/token"
local client_id = "pob"
local scopes = { "account:profile", "account:leagues", "account:characters", "account:trade" }

-- A token this close to its end, in seconds, counts as expired, so that it lasts for
-- the search that asks for it.
local expiry_margin = 60

-- How long to wait for another pob-agent to store its tokens, in seconds. It is longer
-- than a request to the site may take.
local lock_timeout = 90

-- What the system says when another process has the lock.
local lock_taken = "Resource temporarily unavailable"

-- The room taken on the disk for the tokens before asking for them, in bytes: many times
-- what they need.
local reserved_size = 4096

local function failure(code, message)
	return nil, { code = code, message = message }
end

-- Where the token is kept. The functions below take it as `folder`.
local function token_folder()
	local home = platform.home()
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

-- Calls the action while no other pob-agent is asking for tokens: a renewal ends the
-- refresh token that the other one would use. Creates the folder when there is none.
-- The same on Windows, where a file opened without sharing is the lock. The folder is in
-- the user's profile, which other users cannot read.
local function with_windows_lock(folder, path, action)
	local winapi = require("winapi")
	local made, make_err = winapi.make_path(folder)
	if not made then
		return not_stored(folder, make_err)
	end
	local give_up = socket.gettime() + lock_timeout
	local lock, lock_err, taken
	repeat
		lock, lock_err, taken = winapi.lock(path)
		if not lock then
			if not taken or socket.gettime() >= give_up then
				return not_stored(folder, "cannot lock it: " .. lock_err)
			end
			socket.sleep(0.1)
		end
	until lock
	return finally(action, lock.close)
end

local function with_lock(folder, action)
	local path = folder .. "/lock"
	if platform.windows then
		return with_windows_lock(folder, path, action)
	end
	local made, make_err = shell.run(
		'umask 077; mkdir -p -- "$1" && chmod 700 -- "$1" && : >>"$2"', folder, path)
	if not made then
		return not_stored(folder, make_err)
	end
	local lock, open_err = guard.open_for_writing(path)
	if not lock then
		return not_stored(folder, open_err)
	end
	-- The system lets go of the lock when the file is closed, however the process ends.
	return finally(function()
		local give_up = socket.gettime() + lock_timeout
		while true do
			local locked, lock_err = lfs.lock(lock, "w")
			if locked then
				return action()
			elseif lock_err ~= lock_taken or socket.gettime() >= give_up then
				return not_stored(folder, "cannot lock it: " .. lock_err)
			end
			socket.sleep(0.1)
		end
	end, function()
		lock:close()
	end)
end

-- Creates the file that will replace the token's, readable only by the owner. Returns
-- its path.
local function create_token_file(folder)
	if platform.windows then
		local winapi = require("winapi")
		local bytes, random_err = winapi.random_bytes(8)
		if not bytes then
			return not_stored(folder, random_err)
		end
		local path = folder .. "/token." .. bytes:gsub(".", function(byte)
			return ("%02x"):format(byte:byte())
		end)
		local made, make_err = winapi.create_new(path)
		if not made then
			return not_stored(folder, make_err)
		end
		return path
	end
	-- mktemp creates the file with mode 600.
	local created, err = shell.run('umask 077; mktemp -- "$1/token.XXXXXX"', folder)
	if not created then
		return not_stored(folder, err)
	end
	return (created:gsub("\n$", ""))
end

-- Takes the room for the tokens in the file from create_token_file(). The blanks that
-- the tokens do not cover may follow a JSON document.
local function reserve(folder, created)
	local ok, err = guard.write(created, (" "):rep(reserved_size), "r+")
	if not ok then
		return not_stored(folder, err)
	end
	return true
end

-- Writes the tokens to the reserved file and puts it in place of the token's in one step,
-- so that there is never a half-written one.
local function store_tokens(folder, created, tokens)
	local ok, err = guard.write(created, json.encode(tokens) .. "\n", "r+")
	if ok then
		if platform.windows then
			ok, err = require("winapi").replace(created, token_path(folder))
		else
			ok, err = os.rename(created, token_path(folder))
		end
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

-- Asks the site for tokens and stores them, inside with_lock(). The file is created, with
-- its room on the disk, first: the answer to a renewal ends the previous tokens, so a
-- folder that cannot be written to or a full disk must show before it.
local function fetch_and_store_tokens(folder, download, fields)
	local created, create_err = create_token_file(folder)
	if not created then
		return nil, create_err
	end
	return finally(function()
		local reserved, reserve_err = reserve(folder, created)
		if not reserved then
			return nil, reserve_err
		end
		local tokens, fetch_err = fetch_tokens(download, fields)
		if not tokens then
			return nil, fetch_err
		end
		local stored, store_err = store_tokens(folder, created, tokens)
		if not stored then
			return nil, store_err
		end
		return tokens
	end, function()
		-- Once stored, the file no longer has this name.
		os.remove(created)
	end)
end

local function base64url(bytes)
	return (mime.b64(bytes):gsub("[+/=]", { ["+"] = "-", ["/"] = "_", ["="] = "" }))
end

-- The verifier and the state of one login, which nobody can guess.
local function login_secrets()
	local bytes, err
	if platform.windows then
		bytes, err = require("winapi").random_bytes(64)
	else
		local source
		source, err = io.open("/dev/urandom", "rb")
		if source then
			bytes, err = source:read(64)
			source:close()
		end
	end
	if not bytes or #bytes < 64 then
		return failure("no_random_source", "cannot read the system's random source: "
			.. (err or "/dev/urandom gave too little"))
	end
	return { verifier = base64url(bytes:sub(1, 32)), state = base64url(bytes:sub(33)) }
end

-- Signs in with the owner's account and describes the new session. `options` has:
-- `download`, from http.downloader(); `sha2`, PoB's library; `timeout`, the seconds to
-- wait for the browser; and `announce`, called with the address to open.
function session.login(options)
	local folder, folder_err = token_folder()
	if not folder then
		return nil, folder_err
	end
	local secrets, secrets_err = login_secrets()
	if not secrets then
		return nil, secrets_err
	end
	local verifier, state = secrets.verifier, secrets.state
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

	local tokens, tokens_err = with_lock(folder, function()
		return fetch_and_store_tokens(folder, options.download, {
			{ "client_id", client_id },
			{ "grant_type", "authorization_code" },
			{ "code", code },
			{ "redirect_uri", listener.redirect_uri },
			{ "scope", table.concat(scopes, " ") },
			{ "code_verifier", verifier },
		})
	end)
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

-- Renews the expired tokens and returns the new ones.
local function renew(folder, download, expired)
	return with_lock(folder, function()
		-- Another pob-agent may have renewed them during the wait for the lock.
		local tokens = read_tokens(folder) or expired
		if not is_expired(tokens) then
			return tokens
		end
		local renewed, err = fetch_and_store_tokens(folder, download, {
			{ "client_id", client_id },
			{ "grant_type", "refresh_token" },
			{ "refresh_token", tokens.refreshToken },
		})
		if not renewed and err.refused then
			return failure("login_required", "the site refused to renew the session; run `pob-agent login`")
		end
		return renewed, err
	end)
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
		local renewed, err = renew(folder, download, tokens)
		if not renewed then
			return nil, err
		end
		tokens = renewed
	end
	return tokens.accessToken
end

return session
