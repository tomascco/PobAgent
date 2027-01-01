-- Writes the responses of the trade site to a folder, to make test fixtures of them. A
-- file has the response as curl prints it: the status line, the headers and the body.
local lfs = require("lfs")
local path = require("pl.path")
local guard = require("guard")
local shell = require("shell")
local platform = require("platform")

local recorder = {}

local function not_recorded(folder, err)
	return nil, {
		code = "record_failed",
		message = "cannot record the responses in " .. folder .. ": " .. tostring(err),
	}
end

-- The highest number that a file of the folder starts with.
local function last_number(folder)
	local last = 0
	for name in lfs.dir(folder) do
		last = math.max(last, tonumber(name:match("^(%d+)%-")) or 0)
	end
	return last
end

-- The response without its cookies, which may be a session on the site.
local function text_of(response)
	local header = response.header:gsub("(\n[Ss]et%-[Cc]ookie:)[^\r\n]*", "%1 [removed]")
	return header .. response.body
end

local function write(target, text)
	-- Created here, and never over another file, since the guard opens only what exists.
	local created, create_err
	if platform.windows then
		created, create_err = require("winapi").create_new(target)
	else
		created, create_err = shell.run('set -C; : >"$1"', target)
	end
	if not created then
		return nil, create_err
	end
	return guard.write(target, text)
end

-- Prepares the folder, made when there is none. Returns a function that records a response
-- (`header` and `body`) under the kind of its request. The files are numbered in order,
-- after those already there.
function recorder.open(folder)
	-- PoB changes the current folder when it starts.
	folder = path.abspath(folder)
	local made, make_err
	if platform.windows then
		made, make_err = require("winapi").make_path(folder)
	else
		made, make_err = shell.run('mkdir -p -- "$1" && test -w "$1" -a -r "$1"', folder)
	end
	if not made then
		return not_recorded(folder, make_err)
	end
	local number = last_number(folder)
	return function(kind, response)
		number = number + 1
		local target = path.join(folder, ("%03d-%s.http"):format(number, kind))
		local written, err = write(target, text_of(response))
		if not written then
			return not_recorded(folder, err)
		end
		return true
	end
end

return recorder
