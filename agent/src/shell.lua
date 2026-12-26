-- Runs a short shell script to its end, for what Lua cannot do by itself.
local utils = require("pl.utils")

local shell = {}

-- Runs the script with the given arguments ($1, $2...). Returns what it printed, or nil
-- and why it failed.
function shell.run(script, ...)
	-- Penlight raises when it cannot create the files it keeps the output in.
	local ran, ok, status, output, err = pcall(utils.executeex, utils.quote_arg({ "sh", "-c", script, "sh", ... }))
	if not ran then
		return nil, tostring(ok)
	elseif not ok then
		local reason = err:gsub("%s+$", "")
		return nil, reason ~= "" and reason or "it ended with status " .. status .. " and no message"
	end
	return output
end

return shell
