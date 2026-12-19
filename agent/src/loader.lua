-- Boots PoB without its GUI. This is the only module that knows how PoB runs
-- headless: the working directory it needs, its `#@` first line, its log and
-- its start-up prompt. Everything else talks to the handle returned by boot().
-- luacheck: globals main launch build loadBuildFromXML runCallback GetUserPath
-- luacheck: push ignore 121 122
local files = require("files")
local paths = require("paths")

local loader = {}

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

local function is_settings(path)
	return type(path) == "string" and path:match("Settings%.xml$") ~= nil
end

-- The GUI keeps its login token in Settings.xml, so the tool must never open
-- it. It must also never open any file for writing.
local function guard_io()
	local real_open = io.open
	io.open = function(path, mode, ...)
		if is_settings(path) then
			return nil, "No such file or directory"
		end
		mode = mode or "r"
		if mode:find("[wa+]") then
			return nil, "read-only: the tool never opens a file for writing"
		end
		return real_open(path, mode, ...)
	end
end

-- Main exists only after launch:OnInit(), so stub it there. GetUserPath is
-- overridden before OnInit, so the user path PoB sees has no real Settings.xml.
local function protect_main(src)
	if not main then
		return
	end
	main.userPath = src .. "/.pob-agent-user/"
	main.LoadSettings = function()
		return true
	end
	main.SaveSettings = function() end
	main.LoadSharedItems = function()
		return true
	end
end

local function take_prompt()
	if not launch then
		return nil
	end
	local message = launch.promptMsg
	launch.promptMsg = nil
	return message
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
		local text, err = files.read(path)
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

	guard_io()

	local ok, err = pcall(function()
		if not paths.chdir(src) then
			error("cannot change directory to " .. src)
		end
		-- Load the host stubs and Launch before the wrapper. GetUserPath must be
		-- overridden before OnInit, and launch:OnInit is wrapped so Main can be
		-- stubbed as soon as it exists.
		dofile("_SimpleGraphic.def.lua")
		GetUserPath = function()
			return src .. "/.pob-agent-user"
		end
		dofile("Launch.lua")
		if launch then
			launch.CheckForUpdate = function() end
			local on_init = launch.OnInit
			function launch:OnInit(...)
				on_init(self, ...)
				protect_main(src)
			end
		end
		-- PoB must not see the tool's command line; an argument would be read
		-- as a build import link.
		arg = {}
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
	local prompt = take_prompt()
	if prompt then
		return nil, { code = "pob_start_failed", message = clean_prompt(prompt) }
	end
	if not launch or not main then
		return nil, { code = "pob_start_failed", message = "PoB failed to start: no main object" }
	end

	local handle = {}

	function handle.load(xml, name)
		launch.promptMsg = nil
		local loaded_ok, loaded_err = pcall(function()
			loadBuildFromXML(xml, name)
		end)
		if not loaded_ok then
			local message = take_prompt()
			if message then
				return nil, { code = "build_load_failed", message = clean_prompt(message) }
			end
			return nil, {
				code = "build_load_failed",
				message = "PoB could not load the build: " .. tostring(loaded_err),
			}
		end
		local frame_ok, frame_err = pcall(function()
			runCallback("OnFrame")
		end)
		if not frame_ok then
			local message = take_prompt()
			if message then
				return nil, { code = "build_load_failed", message = clean_prompt(message) }
			end
			return nil, {
				code = "build_load_failed",
				message = "PoB could not calculate the build: " .. tostring(frame_err),
			}
		end
		local message = take_prompt()
		if message then
			return nil, { code = "build_load_failed", message = clean_prompt(message) }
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
