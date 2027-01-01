-- Turns the argument of `stats` into XML text. The argument is the name of a
-- build in the builds folder or the path of a file saved by the GUI.
local lfs = require("lfs")
local file = require("pl.file")
local path = require("pl.path")
local platform = require("platform")

local build_input = {}

local default_folder = "/Downloads/PathOfBuildingCommunity-PoE2-Portable (2)/Builds"

local function failure(code, message)
	return nil, { code = code, message = message }
end

local function builds_folder()
	local configured = os.getenv("POB_AGENT_BUILDS_DIR")
	if configured and configured ~= "" then
		return path.abspath(configured)
	end
	if platform.windows then
		return (platform.home() or "") .. "/Documents/Path of Building (PoE2)/Builds"
	end
	return (os.getenv("HOME") or "") .. default_folder
end

local function unknown_name(name, folder)
	local ok, iterator, state = pcall(lfs.dir, folder)
	if not ok then
		return failure("builds_dir_unavailable", "cannot list the builds folder: " .. iterator
			.. "; set POB_AGENT_BUILDS_DIR to use another folder")
	end
	local names = {}
	for entry in iterator, state do
		local found = entry:match("^(.+)%.xml$")
		if found and path.isfile(path.join(folder, entry)) then
			names[#names + 1] = found
		end
	end
	table.sort(names)
	local listing = #names > 0 and "builds: " .. table.concat(names, ", ") or "the folder has no builds"
	return failure("build_not_found", "no build named '" .. name .. "' in " .. folder .. "; " .. listing)
end

function build_input.load(argument)
	local is_path = argument:find(platform.windows and "[/\\]" or "/") or argument:match("%.xml$")
	local folder = not is_path and builds_folder()
	local source = is_path and path.abspath(argument) or path.join(folder, argument .. ".xml")
	local text, err = file.read(source)
	if not text then
		if path.isfile(source) or (is_path and path.exists(source)) then
			return failure("file_unreadable", "cannot read the build file: " .. err)
		elseif is_path then
			return failure("file_not_found", "build file not found: " .. err)
		end
		return unknown_name(argument, folder)
	end
	return {
		-- PoB's XML parser does not know the UTF-8 byte order mark.
		xml = text:gsub("^\239\187\191", ""),
		name = is_path and path.basename(argument):gsub("%.xml$", "") or argument,
		path = source,
		-- Where a portable PoB has its manifest when the build is in its builds folder. For a
		-- build somewhere else there may be no such file.
		manifest = path.join(path.dirname(path.dirname(source)), "manifest.xml"),
	}
end

-- PoB takes any text as a build and falls back to an empty level 1 character,
-- so what is not a PoE2 build is refused here. The parser is PoB's own, the one
-- that reads the build next: call this after the loader has booted PoB. Returns
-- the parsed Build element, the part of the document the rest of the tool reads.
function build_input.check(input)
	if not input.xml:find("%S") then
		return failure("empty_build", "the build file is empty: " .. input.path)
	end
	local document, err = require("xml").ParseXML(input.xml)
	if not document then
		return failure("invalid_xml", "the build file is not valid XML: " .. input.path .. ": " .. err)
	end
	local root = document[1]
	if #document ~= 1 or type(root) ~= "table" then
		return failure("invalid_xml", "the build file is not valid XML: " .. input.path
			.. ": expected a single root element")
	end
	if root.elem ~= "PathOfBuilding2" then
		return failure("not_a_poe2_build", "not a PoE2 build: the root element is '" .. root.elem
			.. "', not 'PathOfBuilding2': " .. input.path)
	end
	for _, child in ipairs(root) do
		if child.elem == "Build" then
			return child
		end
	end
	return failure("not_a_poe2_build", "not a PoE2 build: it has no 'Build' element: " .. input.path)
end

return build_input
