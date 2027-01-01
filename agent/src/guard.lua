-- Limits what the process may open, PoB included. The GUI keeps its login
-- token in Settings.xml, so that file is never opened, whoever asks for it;
-- and nothing is ever opened for writing, except through open_for_writing().
local guard = {}

local real_open = io.open

local windows = package.config:sub(1, 1) == "\\"

-- The name of the file that a path opens. Windows opens the same file under other names:
-- with dots or blanks at the end, with a stream after a colon, or with its short 8.3 name.
local function file_name(path)
	if not windows then
		return path:match("[^/\\]*$")
	end
	local name = require("winapi").long_path(path):match("[^/\\]*$")
	return (name:gsub("^%a:", ""):gsub(":.*$", ""):gsub("[%. ]+$", ""))
end

local function is_settings(path)
	return type(path) == "string" and file_name(path):lower() == "settings.xml"
end

local function refuse_settings(path)
	return nil, path .. ": refused, PoB keeps its login token in this file"
end

function guard.install()
	io.open = function(path, mode, ...) -- luacheck: ignore 122
		if is_settings(path) then
			return refuse_settings(path)
		end
		mode = mode or "r"
		if mode:find("[wa+]") then
			return nil, path .. ": refused, the tool never opens a file for writing"
		end
		return real_open(path, mode, ...)
	end
end

-- For the tool's own files: the token's, its lock, the pipe with the options of `curl`
-- and the recorded responses. The file must exist already, created with the mode it needs. `mode` is "w"
-- unless given.
function guard.open_for_writing(path, mode)
	if is_settings(path) then
		return refuse_settings(path)
	end
	-- Binary on Windows, which would otherwise turn each newline into two bytes.
	mode = mode or "w"
	return real_open(path, windows and mode .. "b" or mode)
end

-- Writes the text to such a file. The mode "r+" leaves the bytes after it as they are.
function guard.write(path, text, mode)
	local output, err = guard.open_for_writing(path, mode)
	if not output then
		return nil, err
	end
	local written, write_err = output:write(text)
	local closed, close_err = output:close()
	return written and closed, write_err or close_err
end

return guard
