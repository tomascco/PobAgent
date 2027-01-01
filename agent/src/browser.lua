-- Opens an address in the user's browser, through the system's `xdg-open`.
local shell = require("shell")
local platform = require("platform")

local browser = {}

-- How long to wait for `xdg-open`, in seconds. It may stay for as long as the browser is open.
local longest_wait = 5

-- What the exit codes in `man xdg-open` mean.
local failures = {
	[1] = "it did not understand its arguments",
	[2] = "it did not find the file",
	[3] = "it did not find a browser",
	[4] = "the browser failed",
}

-- Opens the address $1. Prints the exit code of `xdg-open`, or nothing when it is still
-- running after $2 seconds. It goes on running then: it has a session of its own, and nothing
-- of this process is open in it, or whoever reads our output would wait for the browser.
local script = [[
	command -v xdg-open >/dev/null || { echo missing; exit; }
	{
		{ setsid xdg-open "$1" </dev/null >/dev/null 2>&1; echo $?; } 2>/dev/null &
	} | timeout "$2" head -n 1
	status=$?
	[ $status -eq 124 ] || exit $status
]]

-- Returns true, or nil and the error.
function browser.open(address)
	if platform.windows then
		local opened, err = require("winapi").open_address(address)
		if not opened then
			return nil, { code = "open_failed", message = "cannot open the browser: " .. err }
		end
		return true
	end
	local printed, run_err = shell.run(script, address, tostring(longest_wait))
	if printed == "" or tonumber(printed) == 0 then
		return true
	end
	local reason
	if not printed then
		reason = "cannot run xdg-open: " .. run_err
	elseif printed == "missing\n" then
		reason = "xdg-open is not installed"
	else
		local meaning = failures[tonumber(printed)]
		reason = "xdg-open ended with exit code " .. printed:gsub("%s", "") .. (meaning and ": " .. meaning or "")
	end
	return nil, { code = "open_failed", message = "cannot open the browser: " .. reason }
end

return browser
