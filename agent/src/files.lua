-- Reads a whole file. Shared by the loader and the command line.
local files = {}

local ENOENT = 2
local ENOTDIR = 20

-- Returns the text, or nil, a message and whether the file does not exist.
-- A file that exists but cannot be read (a folder, no permission) is not
-- reported as missing.
function files.read(path)
	local file, err, errno = io.open(path, "rb")
	if not file then
		return nil, err, errno == ENOENT or errno == ENOTDIR
	end
	local text, read_err = file:read("*a")
	file:close()
	if not text then
		return nil, path .. ": " .. tostring(read_err or "could not read the file"), false
	end
	return text
end

return files
