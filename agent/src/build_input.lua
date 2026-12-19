-- Turns the argument of `stats` into XML text. The argument is a path to a
-- build saved by the GUI.
local files = require("files")
local paths = require("paths")

local build_input = {}

function build_input.load(argument)
	local path = paths.absolute(argument)
	local text = files.read(path)
	if not text then
		return nil, { code = "file_not_found", message = "build file not found: " .. path }
	end
	return {
		xml = text,
		name = paths.basename(argument):gsub("%.xml$", ""),
		path = path,
	}
end

return build_input
