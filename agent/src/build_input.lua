-- Turns the argument of `stats` into XML text, refusing what PoB would quietly
-- load as an empty character.
local paths = require("paths")
local xml_check = require("xml_check")

local build_input = {}

local function read_file(path)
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

local function shell_quote(value)
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function default_builds_dir()
	local home = os.getenv("HOME")
	if not home or home == "" then
		return nil
	end
	return home .. "/Downloads/PathOfBuildingCommunity-PoE2-Portable (2)/Builds"
end

local function list_builds(dir)
	local pipe = io.popen("ls -1 " .. shell_quote(dir))
	if not pipe then
		return nil
	end
	local names = {}
	for line in pipe:lines() do
		local name = line:match("^(.+)%.xml$")
		if name then
			names[#names + 1] = name
		end
	end
	pipe:close()
	table.sort(names)
	return names
end

function build_input.load(argument)
	local is_path = argument:find("/", 1, true) ~= nil or argument:match("%.xml$") ~= nil
	local path, name, builds_dir
	if is_path then
		path = argument
		name = paths.basename(argument):gsub("%.xml$", "")
	else
		builds_dir = os.getenv("POB_AGENT_BUILDS_DIR")
		if not builds_dir or builds_dir == "" then
			builds_dir = default_builds_dir()
		end
		if not builds_dir then
			return nil, {
				code = "builds_dir_unset",
				message = "POB_AGENT_BUILDS_DIR is not set and HOME is unknown, so there is no builds folder",
			}
		end
		path = builds_dir .. "/" .. argument .. ".xml"
		name = argument
	end

	path = paths.absolute(path)
	local text = read_file(path)
	if not text then
		local message = "build file not found: " .. path
		if not is_path then
			local available = list_builds(builds_dir)
			if available and #available > 0 then
				message = message .. "; available builds: " .. table.concat(available, ", ")
			end
		end
		return nil, { code = is_path and "file_not_found" or "build_not_found", message = message }
	end

	local valid, reason = xml_check.validate(text)
	if not valid then
		return nil, {
			code = "invalid_build",
			message = "not a Path of Building (PoE2) build: " .. path .. " (" .. tostring(reason) .. ")",
		}
	end
	return { xml = text, name = name, path = path }
end

return build_input
