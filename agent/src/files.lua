-- Reads a whole file. Shared by the loader and the command line.
local files = {}

function files.read(path)
	local file, err = io.open(path, "rb")
	if not file then
		return nil, err
	end
	local text = file:read("*a")
	file:close()
	if not text then
		return nil, "could not read the file"
	end
	return text
end

return files
