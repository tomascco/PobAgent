-- Decides whether a listing keeps the defences of the build, from PoB's output before and
-- after it is equipped. What counts is the final stats, not the mods of the item.
local tablex = require("pl.tablex")
local checks = require("checks")

local constraints = {}

local resistances = { "FireResist", "ColdResist", "LightningResist", "ChaosResist" }

-- How much the stat falls, as a part of what it was: 0 when it does not, and infinity when it is
-- no longer a number or no longer infinite.
local function fall(stat, before, after)
	local old, new = before[stat], after[stat]
	if old ~= old or new >= old then
		return 0
	elseif new ~= new or old == math.huge then
		return math.huge
	end
	return (old - new) / math.max(math.abs(old), 1)
end

local function sum_of_falls(stats, before, after)
	local sum = 0
	for _, stat in ipairs(stats) do
		sum = sum + fall(stat, before, after)
	end
	return sum
end

local function falls_of(stats)
	return function(before, after)
		return sum_of_falls(stats, before, after)
	end
end

-- Each resistance at its maximum before has to keep at least the value it had, whatever its
-- maximum is after.
local function falls_of_capped(before, after)
	return sum_of_falls(tablex.filter(resistances, function(resistance)
		return before["Missing" .. resistance] == 0
	end), before, after)
end

-- The function of each mode that adds up what falls and should not.
local modes = {
	strict = falls_of({
		"FireResist", "ColdResist", "LightningResist", "ChaosResist",
		-- With the excess over the maximum. The excess alone would not do: it also falls when
		-- the maximum rises.
		"FireResistTotal", "ColdResistTotal", "LightningResistTotal", "ChaosResistTotal",
		"Life", "EnergyShield", "Armour", "Evasion", "TotalEHP",
	}),
	cap = falls_of_capped,
	aggregate = falls_of({
		"TotalEHP", "PhysicalMaximumHitTaken", "FireMaximumHitTaken", "ColdMaximumHitTaken",
		"LightningMaximumHitTaken", "ChaosMaximumHitTaken",
	}),
}

-- The modes that a request's `constraints` takes in the request.
constraints.modes = { "strict", "cap", "aggregate" }
constraints.check = checks.one_of(constraints.modes)

-- How far the listing is from being kept in the mode, one of those `constraints` takes in the
-- request: 0 when it is kept.
function constraints.shortfall(mode, before, after)
	return modes[mode](before, after)
end

return constraints
