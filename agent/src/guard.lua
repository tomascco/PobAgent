-- Limits what the process may open, PoB included. The GUI keeps its login
-- token in Settings.xml, so that file is never opened, whoever asks for it;
-- and nothing is ever opened for writing.
local guard = {}

local function is_settings(path)
	return type(path) == "string" and path:lower():match("[^/\\]*$") == "settings.xml"
end

function guard.install()
	local real_open = io.open
	io.open = function(path, mode, ...) -- luacheck: ignore 122
		if is_settings(path) then
			return nil, path .. ": refused, PoB keeps its login token in this file"
		end
		mode = mode or "r"
		if mode:find("[wa+]") then
			return nil, path .. ": refused, the tool never opens a file for writing"
		end
		return real_open(path, mode, ...)
	end
end

return guard
