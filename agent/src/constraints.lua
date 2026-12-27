-- Decides whether a listing keeps the defences of the build, from PoB's output before and
-- after it is equipped. What counts is the final stats, not the mods of the item.
local constraints = {}

local resistances = { "FireResist", "ColdResist", "LightningResist", "ChaosResist" }

-- Whether the stat is lower than before, or is no longer a number.
local function falls(stat, before, after)
	local old, new = before[stat], after[stat]
	return old == old and (new < old or new ~= new)
end

local function none_falls(stats)
	return function(before, after)
		for _, stat in ipairs(stats) do
			if falls(stat, before, after) then
				return false
			end
		end
		return true
	end
end

-- Whether each resistance at its maximum before keeps at least the value it had, whatever
-- its maximum is after.
local function keeps_capped(before, after)
	for _, resistance in ipairs(resistances) do
		if before["Missing" .. resistance] == 0 and falls(resistance, before, after) then
			return false
		end
	end
	return true
end

-- The function of each mode that tells whether the listing is kept.
local modes = {
	strict = none_falls({
		"FireResist", "ColdResist", "LightningResist", "ChaosResist",
		-- With the excess over the maximum. The excess alone would not do: it also falls when
		-- the maximum rises.
		"FireResistTotal", "ColdResistTotal", "LightningResistTotal", "ChaosResistTotal",
		"Life", "EnergyShield", "Armour", "Evasion", "TotalEHP",
	}),
	cap = keeps_capped,
	aggregate = none_falls({
		"TotalEHP", "PhysicalMaximumHitTaken", "FireMaximumHitTaken", "ColdMaximumHitTaken",
		"LightningMaximumHitTaken", "ChaosMaximumHitTaken",
	}),
}

-- Whether the listing is kept in the mode, one of those `constraints` takes in the request.
function constraints.keeps(mode, before, after)
	return modes[mode](before, after)
end

return constraints
