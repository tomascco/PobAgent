-- Boots PoB without its GUI. This is the only module that knows how PoB runs
-- headless: the working directory it needs, its `#@` first line, its log, its
-- start-up prompt, the compression its stubs lack, a cache that goes wrong between
-- calculations and what it does only when it draws. Everything else talks to the
-- handle returned by boot(), or takes what it needs from data(), library(), version()
-- and manifest_version() when PoB does not have to run.
-- luacheck: globals Deflate main launch build loadBuildFromXML runCallback PLoadModule GlobalCache
-- luacheck: globals data itemLib new
-- luacheck: push ignore 121 122
local lfs = require("lfs")
local file = require("pl.file")
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")
local zlib = require("zlib")
local uniques = require("uniques")
local platform = require("platform")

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

-- Reads through io.open, so that the guard sees every PoB file loaded here.
local function load_neutralized(path)
	local text, err = file.read(path)
	if not text then
		error("cannot open '" .. path .. "': " .. tostring(err))
	end
	local chunk, load_err = loadstring(neutralized(text), "@" .. path)
	if not chunk then
		error(load_err)
	end
	return chunk
end

-- Standard output holds only the tool's JSON document, so what PoB prints goes
-- to standard error.
local function print_to_stderr()
	print = function(...)
		local parts = {}
		for index = 1, select("#", ...) do
			parts[index] = tostring(select(index, ...))
		end
		io.stderr:write(table.concat(parts, "\t"), "\n")
	end
end

-- PoB's unique items by name, each one made when it is first asked for. To judge an item PoB
-- looks up only the unique with its name, and making all of them takes longer than the rest
-- of the start-up.
local function lazy_uniques()
	local pending
	return setmetatable({}, {
		__index = function(list, name)
			pending = pending or tablex.reduce(tablex.insertvalues, tablex.values(data.uniques), {})
			local index = 1
			while index <= #pending do
				if stringx.startswith(name, uniques.title_of(pending[index]) .. ", ") then
					-- Out of the list first: an item looks itself up while it is made.
					local item = new("Item"):Item(table.remove(pending, index), "UNIQUE", true)
					if item.base then
						itemLib.addRuneforgingBaseVariants(item)
						rawset(list, item.name, item)
					end
				else
					index = index + 1
				end
			end
			return rawget(list, name)
		end,
	})
end

-- PoB's Main reads Settings.xml (where the GUI keeps its login token) from
-- inside main:Init and saves it on the way out. Stub those methods on the Main
-- object before launch:OnInit runs Init, so the settings are neither loaded
-- nor saved, wherever PoB's user path points. Init also leaves a task that makes every
-- unique and rare item of PoB's lists on the first frame; only its item browser needs them all.
local function protect_main(main_object)
	main_object.LoadSettings = function()
		return true
	end
	main_object.LoadSharedItems = function()
		return true
	end
	main_object.SaveSettings = function() end
	local init = main_object.Init
	main_object.Init = function(self, ...)
		init(self, ...)
		self.onFrameFuncs.LoadItems = nil
		self.uniqueDB = { list = lazy_uniques() }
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

-- The folder of PoB's sources, or the error to report when it is not there.
local function find_sources(root)
	local layout = platform.pob_layout(root)
	local src = layout.src
	local probe = io.open((layout.stubs or src) .. "/HeadlessWrapper.lua", "r")
	-- With the stubs apart, also see that PoB itself is installed.
	if probe and layout.stubs then
		probe:close()
		probe = io.open(src .. "/Launch.lua", "r")
	end
	if not probe then
		local hint = platform.windows and "install Path of Building (PoE2) and run setup.ps1"
			or "run `git submodule update --init`"
		return nil, {
			code = "pob_missing",
			message = "PoB sources not found at " .. src .. "; " .. hint,
		}
	end
	probe:close()
	return src, nil, layout
end

-- Reads some of PoB's plain data files, named as under its Data folder, without
-- booting PoB. Returns what each file returns, by name.
function loader.data(root, names)
	local src, err = find_sources(root)
	if not src then
		return nil, err
	end
	print_to_stderr()
	local data = {}
	for _, name in ipairs(names) do
		local ok, content = pcall(function()
			return load_neutralized(src .. "/Data/" .. name .. ".lua")()
		end)
		if not ok then
			return nil, { code = "pob_data_failed", message = "cannot read PoB's data: " .. tostring(content) }
		end
		data[name] = content
	end
	return data
end

-- One of the libraries PoB carries, named as under its runtime/lua folder, without
-- booting PoB.
function loader.library(root, name)
	local _, err, layout = find_sources(root)
	if err then
		return nil, err
	end
	print_to_stderr()
	local ok, library = pcall(function()
		return load_neutralized(layout.runtime .. "/" .. name .. ".lua")()
	end)
	if not ok then
		return nil, { code = "pob_library_failed", message = "cannot load PoB's library: " .. tostring(library) }
	end
	return library
end

-- The version that the manifest.xml of a PoB tells, read as Launch.lua does. Nil when the file
-- cannot be read or has none.
function loader.manifest_version(root, path)
	local text = file.read(path)
	local xml = text and loader.library(root, "xml")
	local manifest = xml and xml.ParseXML(text)
	local top = manifest and manifest[1]
	if type(top) ~= "table" or top.elem ~= "PoBVersion" then
		return nil
	end
	for _, node in ipairs(top) do
		if node.elem == "Version" then
			return node.attrib.number ~= "" and node.attrib.number or nil
		end
	end
	return nil
end

-- What Launch.lua has as the version when the manifest does not tell it.
loader.unknown_version = "?"

-- The version of the PoB that the tool runs.
function loader.version(root)
	return loader.manifest_version(root, platform.pob_layout(root).manifest) or loader.unknown_version
end

-- Makes PoB read the radius jewels again in each calculation. It keeps their mods from one to
-- the next and notices a new jewel only after giving the mods of the last one to a passive, so
-- a jewel tried in a socket would come out wrong.
local function forget_radius_jewels(calcs)
	local init_env = calcs.initEnv
	calcs.initEnv = function(for_build, mode, ...)
		GlobalCache.cachedData[mode].radiusJewelData = nil
		return init_env(for_build, mode, ...)
	end
end

-- PoB's Deflate, which its headless stubs leave empty: the data compressed, with the header of
-- gzip or else that of zlib.
local function deflate(text, is_gzip)
	-- zlib takes the size of its window, 15 for the largest, plus 16 for the gzip header.
	return (zlib.deflate(nil, is_gzip and 31 or 15)(text, "finish"))
end

function loader.boot(root)
	local src, sources_err, layout = find_sources(root)
	if not src then
		return nil, sources_err
	end
	local runtime = layout.runtime
	local wrapper = (layout.stubs or src) .. "/HeadlessWrapper.lua"

	package.path = src .. "/?.lua;" .. runtime .. "/?.lua;" .. runtime .. "/?/init.lua;" .. package.path

	local saved_read = io.read
	local saved_dofile = dofile
	local saved_arg = arg
	local loaded = {}

	print_to_stderr()

	-- The headless wrapper waits for a key after a start-up failure. There is
	-- nobody to press it, so make the read return immediately.
	io.read = function()
		return nil
	end

	dofile = function(path)
		if loaded[path] then
			return
		end
		-- An installed PoB does not ship its headless stubs.
		local source = path
		if layout.stubs and path == "_SimpleGraphic.def.lua" then
			source = layout.stubs .. "/" .. path
		end
		local result = load_neutralized(source)()
		loaded[path] = true
		return result
	end

	local ok, err = pcall(function()
		if not lfs.chdir(src) then
			error("cannot change directory to " .. src)
		end
		-- Load the host stubs and Launch before the wrapper; dofile runs each
		-- file once, so the wrapper keeps these overrides. launch:OnInit loads
		-- Modules/Main through PLoadModule and calls Init right after, so that is
		-- the one place where Main can be stubbed before it reads its settings.
		dofile("_SimpleGraphic.def.lua")
		Deflate = deflate
		local pload_module = PLoadModule
		PLoadModule = function(name, ...)
			local results = { pload_module(name, ...) }
			if name == "Modules/Main" and type(results[2]) == "table" then
				protect_main(results[2])
			end
			return unpack(results, 1, table.maxn(results))
		end
		dofile("Launch.lua")
		if launch then
			launch.CheckForUpdate = function() end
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
		local message = take_prompt()
		if message then
			return nil, { code = "build_load_failed", message = clean_prompt(message) }
		end
		if not loaded_ok then
			return nil, {
				code = "build_load_failed",
				message = "PoB could not load the build: " .. tostring(loaded_err),
			}
		end
		if not build then
			return nil, { code = "build_load_failed", message = "PoB returned no build" }
		end
		forget_radius_jewels(build.calcsTab.calcs)
		-- PoB marks the sockets that are not allocated only when it draws the Items view, so in
		-- a build saved in another view all of them would pass as allocated.
		build.itemsTab:UpdateSockets()
		return build
	end

	return handle
end

-- luacheck: pop

return loader
