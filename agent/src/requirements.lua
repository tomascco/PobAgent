-- What the build has to meet to use its items and skills.
local requirements = {}

-- Whether the output asks for more of the attribute than the build has.
local function lacks(attribute)
	return function(output)
		return (output["Req" .. attribute] or 0) > (output[attribute] or 0)
	end
end

-- What the build has to meet, in the order they are printed.
local known = {
	{ name = "Spirit", unmet = function(output)
		return (output.SpiritUnreserved or 0) < 0
	end },
	{ name = "Strength", unmet = lacks("Str") },
	{ name = "Dexterity", unmet = lacks("Dex") },
	{ name = "Intelligence", unmet = lacks("Int") },
}

-- The names of those that PoB's output meets before and not after, or nil when there is none.
function requirements.unmet(before, after)
	local names = {}
	for _, requirement in ipairs(known) do
		if requirement.unmet(after) and not requirement.unmet(before) then
			names[#names + 1] = requirement.name
		end
	end
	return #names > 0 and names or nil
end

return requirements
