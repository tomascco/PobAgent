-- Boots PoB without its GUI. This is the only module that knows how PoB runs
-- headless: the working directory it needs, its `#@` first line, its log and
-- its start-up prompt. Everything else talks to the handle returned by boot().
-- luacheck: globals main launch build loadBuildFromXML runCallback
-- luacheck: push ignore 121 122
local paths = require("paths")

local loader = {}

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

local function clean_prompt(message)
	if not message then
		return "PoB failed to start"
	end
	return (message:gsub("%^%d", ""))
end

-- PoB's entry files start with `#@`, which the system LuaJIT rejects. Replace
-- those two bytes with a comment so line numbers do not move.
local function neutralized(text)
	return (text:gsub("^#@", "--", 1))
end

function loader.boot(root)
	local src = root .. "/pob/src"
	local runtime = root .. "/pob/runtime/lua"
	local wrapper = src .. "/HeadlessWrapper.lua"

	local probe = io.open(wrapper, "r")
	if not probe then
		return nil, {
			code = "pob_missing",
			message = "PoB sources not found at " .. src .. "; run `git submodule update --init`",
		}
	end
	probe:close()

	package.path = src .. "/?.lua;" .. runtime .. "/?.lua;" .. runtime .. "/?/init.lua;" .. package.path

	local saved_read = io.read
	local saved_dofile = dofile
	local saved_arg = arg
	local loaded = {}

	print = function(...)
		local parts = {}
		for index = 1, select("#", ...) do
			parts[index] = tostring(select(index, ...))
		end
		io.stderr:write(table.concat(parts, "\t"), "\n")
	end

	-- The headless wrapper waits for a key after a start-up failure. There is
	-- nobody to press it, so make the read return immediately.
	io.read = function()
		return nil
	end

	local function load_neutralized(path)
		local text, err = read_file(path)
		if not text then
			error("cannot open '" .. path .. "': " .. tostring(err))
		end
		local chunk, load_err = loadstring(neutralized(text), "@" .. path)
		if not chunk then
			error(load_err)
		end
		return chunk
	end

	dofile = function(path)
		if loaded[path] then
			return
		end
		local result = load_neutralized(path)()
		loaded[path] = true
		return result
	end

	local ok, err = pcall(function()
		if not paths.chdir(src) then
			error("cannot change directory to " .. src)
		end
		-- Load the host stubs and Launch before the wrapper so Main exists and
		-- its settings files can be stubbed before OnInit reads them.
		dofile("_SimpleGraphic.def.lua")
		dofile("Launch.lua")
		if main then
			main.LoadSettings = function()
				return true
			end
			main.SaveSettings = function() end
			main.LoadSharedItems = function()
				return true
			end
		end
		if launch then
			launch.CheckForUpdate = function() end
		end
		dofile(wrapper)
	end)

	io.read = saved_read
	arg = saved_arg
	dofile = saved_dofile

	if not ok then
		return nil, {
			code = "pob_start_failed",
			message = "PoB failed to start: " .. tostring(err),
		}
	end
	if not launch or not main then
		return nil, { code = "pob_start_failed", message = "PoB failed to start: no main object" }
	end
	if launch.promptMsg then
		return nil, { code = "pob_start_failed", message = clean_prompt(launch.promptMsg) }
	end

	local handle = {}

	function handle.load(xml, name)
		local loaded_ok, loaded_err = pcall(function()
			loadBuildFromXML(xml, name)
		end)
		if not loaded_ok then
			return nil, {
				code = "build_load_failed",
				message = "PoB could not load the build: " .. tostring(loaded_err),
			}
		end
		local frame_ok, frame_err = pcall(function()
			runCallback("OnFrame")
		end)
		if not frame_ok then
			return nil, {
				code = "build_load_failed",
				message = "PoB could not calculate the build: " .. tostring(frame_err),
			}
		end
		if launch.promptMsg then
			return nil, { code = "build_load_failed", message = clean_prompt(launch.promptMsg) }
		end
		if not build then
			return nil, { code = "build_load_failed", message = "PoB returned no build" }
		end
		return build
	end

	return handle
end

-- luacheck: pop

return loader
