-- Limits what the process may open, PoB included. The GUI keeps its login
-- token in Settings.xml, so that file is never opened, whoever asks for it;
-- and nothing is ever opened for writing, except through open_for_writing().
local guard = {}

local real_open = io.open

local windows = package.config:sub(1, 1) == "\\"

-- The last name of a path, without the stream that may follow it on Windows, nor the dots
-- and blanks that Windows leaves out at the end.
local function windows_name(path)
	return (path:match("[^/\\]*$"):gsub("^%a:", ""):gsub(":.*$", ""):gsub("[%. ]+$", ""))
end

local function is_settings_name(name)
	return name:lower() == "settings.xml"
end

-- Whether the path opens PoB's settings. Windows opens the same file under many names, such
-- as `Settings.xml/.` or a link, so there the system also tells which file it is. The name
-- as written counts too: the file may not be there yet.
local function is_settings(path)
	if type(path) ~= "string" then
		return false
	elseif not windows then
		return is_settings_name(path:match("[^/\\]*$"))
	end
	local winapi = require("winapi")
	local opened = winapi.final_path(path)
	return is_settings_name(windows_name(winapi.full_path(path)))
		or opened ~= nil and is_settings_name(windows_name(opened))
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
