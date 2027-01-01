-- The part of LuaFileSystem that the tool and Penlight use, on Windows' own calls.
local winapi = require("winapi")

local lfs = {}

function lfs.attributes(path, request)
	local attributes, err = winapi.attributes(path)
	if not attributes then
		return nil, "cannot obtain information from file '" .. path .. "': " .. err
	end
	if type(request) == "string" then
		return attributes[request]
	end
	return attributes
end

lfs.symlinkattributes = lfs.attributes

function lfs.dir(path)
	local names, err = winapi.list(path)
	if not names then
		error("cannot open " .. path .. ": " .. err, 2)
	end
	local index = 0
	return function()
		index = index + 1
		return names[index]
	end, { close = function() end }
end

lfs.currentdir = winapi.current_directory
lfs.chdir = winapi.change_directory
lfs.mkdir = winapi.make_directory
lfs.rmdir = winapi.remove_directory

return lfs
