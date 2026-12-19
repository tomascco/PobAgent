-- Path helpers used before PoB changes the working directory.
local paths = {}

local ffi = require("ffi")
ffi.cdef[[
char *getcwd(char *buf, size_t size);
int chdir(const char *path);
]]

function paths.getcwd()
	local buf = ffi.new("char[4096]")
	if ffi.C.getcwd(buf, 4096) == nil then
		return nil
	end
	return ffi.string(buf)
end

function paths.absolute(path)
	if path:sub(1, 1) == "/" then
		return path
	end
	local cwd = paths.getcwd()
	if not cwd then
		return path
	end
	return cwd .. "/" .. path
end

function paths.dirname(path)
	local dir = path:match("^(.*)/[^/]*$")
	if not dir or dir == "" then
		return "."
	end
	return dir
end

function paths.basename(path)
	return path:match("([^/]*)$")
end

function paths.chdir(path)
	return ffi.C.chdir(path) == 0
end

return paths
