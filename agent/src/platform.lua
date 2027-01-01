-- What differs between the systems: where PoB and the user's files are.
local platform = {}

platform.windows = package.config:sub(1, 1) == "\\"

local function env(name)
	local value = os.getenv(name)
	return value ~= "" and value or nil
end

-- The user's home folder, or nil. On Windows HOME may come from another tool and be a
-- folder that other users can read, which would not do for the token.
function platform.home()
	return platform.windows and env("USERPROFILE") or env("HOME")
end

-- The folder of an installed PoB, used on Windows when there is no pob/ submodule.
function platform.installed_pob()
	local configured = env("POB_AGENT_POB_DIR")
	local appdata = env("APPDATA")
	local folder = configured or (appdata and appdata .. "/Path of Building Community (PoE2)")
	return folder and (folder:gsub("\\", "/"))
end

-- Where PoB's parts are: `src`, `runtime` (its Lua libraries), `manifest`, `stubs` (the
-- folder of the headless files, when `src` does not have them) and `natives` (the folder
-- of the DLLs).
function platform.pob_layout(root)
	local submodule = io.open(root .. "/pob/src/HeadlessWrapper.lua", "r")
	if submodule then
		submodule:close()
	end
	local installed = platform.windows and platform.installed_pob()
	if installed and not submodule then
		return {
			src = installed,
			runtime = installed .. "/lua",
			manifest = installed .. "/manifest.xml",
			stubs = root .. "/vendor/pob",
			natives = installed,
		}
	end
	return {
		src = root .. "/pob/src",
		runtime = root .. "/pob/runtime/lua",
		manifest = root .. "/pob/manifest.xml",
		natives = platform.windows and installed or nil,
	}
end

return platform
