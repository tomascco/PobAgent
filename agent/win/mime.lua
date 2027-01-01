-- The one function of LuaSocket's mime that the login uses, on PoB's base64 library.
local base64 = require("base64")

return {
	b64 = function(bytes)
		return (base64.encode(bytes))
	end,
}
