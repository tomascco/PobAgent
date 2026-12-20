-- Path helpers used before PoB changes the working directory.
local lfs = require("lfs")

local paths = {}

function paths.absolute(path)
	if path:sub(1, 1) == "/" then
		return path
	end
	return assert(lfs.currentdir()) .. "/" .. path
end

function paths.basename(path)
	return path:match("([^/]*)$")
end

return paths
