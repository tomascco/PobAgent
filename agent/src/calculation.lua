-- Runs PoB's what-if calculator and scores overrides of the build, as `trade` and `anoints`
-- do. The build itself stays as it is.
-- luacheck: globals new
local constraints = require("constraints")
local finally = require("finally")
local stats = require("stats")

local calculation = {}

-- A stand-in for a table: the given fields and, for the others, those of the table.
local function with_fields(original, fields)
	return setmetatable(fields, { __index = original })
end

-- A stand-in for the build where nothing gives Runic Ward. An override of 0 would not do:
-- PoB still adds what each piece of armour has.
local function without_runic_ward(build)
	local mods = new("ModList"):ModList()
	mods:AddList(build.configTab.modList)
	mods:NewMod("Ward", "MORE", -100, "Runic Ward left out")
	return with_fields(build, { configTab = with_fields(build.configTab, { modList = mods }) })
end

-- Runs PoB's calculator. Returns its output and the environment it came from, which the
-- calculator keeps to itself: the first one that it passes to calcs.perform. The others
-- are of the skills in Full DPS.
local function calculate(calcs, calculator, override)
	local perform = calcs.perform
	local env
	calcs.perform = function(performed, ...)
		env = env or performed
		return perform(performed, ...)
	end
	local output = finally(function()
		return calculator(override)
	end, function()
		calcs.perform = perform
	end)
	return output, env
end

-- The output with what `stats` prints and only PoB's calcs.buildOutput adds, computed as
-- there: the sums of increases and, when no skill is in Full DPS, its zeros.
local function complete_output(output, env)
	local tree = { source = "Tree" }
	local function increased(config, ...)
		return env.modDB:Sum("INC", config, ...)
	end
	return with_fields(output, {
		SkillDPS = output.SkillDPS or {},
		FullDPS = output.FullDPS or 0,
		FullDotDPS = output.FullDotDPS or 0,
		["Spec:LifeInc"] = increased(nil, "Life"),
		["Spec:ManaInc"] = increased(tree, "Mana"),
		["Spec:ArmourInc"] = increased(tree, "Armour", "ArmourAndEvasion"),
		["Spec:EvasionInc"] = increased(tree, "Evasion", "ArmourAndEvasion"),
		["Spec:EnergyShieldInc"] = increased(tree, "EnergyShield"),
	})
end

-- The stats of the build with the override, or as it is without one, and PoB's output.
function calculation.read_stats(build, calculator, override)
	local output, env = calculate(build.calcsTab.calcs, calculator, override)
	local calcs_tab = with_fields(build.calcsTab, { mainOutput = complete_output(output, env), mainEnv = env })
	return stats.from_build(with_fields(build, { calcsTab = calcs_tab })), output
end

-- Whether a gain above another comes first, or nil when they are the same, so that the
-- caller breaks the tie. One whose gain is not a number (nan) comes after all that have one.
function calculation.gain_order(left, right)
	local left_is_nan, right_is_nan = left ~= left, right ~= right
	if left_is_nan ~= right_is_nan then
		return right_is_nan
	elseif not left_is_nan and left ~= right then
		return left > right
	end
end

-- Judges overrides of the build, scoring with PoB's entries for the stats (`weights`) and
-- checking the constraints mode, if any. The score and the constraints leave Runic Ward out,
-- unless `include_runic_ward` says otherwise.
function calculation.new_judge(build, weights, mode, include_runic_ward)
	local calculator = build.calcsTab:GetMiscCalculator()
	local before, output_before = calculation.read_stats(build, calculator)
	local compared_calculator, compared_before = calculator, output_before
	if not include_runic_ward then
		compared_calculator, compared_before = build.calcsTab.calcs.getMiscCalculator(without_runic_ward(build))
	end
	-- PoB's trade pane, only for the functions of its score, which read nothing else of it.
	-- Its constructor is left out on purpose: it changes the build's items tab.
	local pane = new("TradeQuery")
	pane.statSortSelectionList = weights

	local judge = { calculator = calculator, before = before, output_before = output_before }

	-- The gain and the shortfall of the constraint of the build with the override.
	function judge.score(override)
		local after = compared_calculator(override)
		local details = pane:ComputeStatDetails(compared_before, after)
		return {
			gain = pane:GetResultScorePercent({ statDetails = details }),
			shortfall = mode and constraints.shortfall(mode, compared_before, after) or 0,
		}
	end

	-- The stats and output of the build with the override, as `stats` reads them.
	function judge.after(override)
		return calculation.read_stats(build, calculator, override)
	end

	return judge
end

return calculation
