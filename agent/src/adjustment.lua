-- Changes the quality and the anoints of an item. For a listing, as the owner does after buying it,
-- so that it is judged as it will be worn. PoB's own functions for this do not fit: NormaliseQuality changes
-- sanctified items and flasks, and raises to the default quality set in PoB's options, not
-- always 20%; CopyAnointsAndAugments copies every enchantment, also those of a corruption, and erases
-- the listing's when the equipped item has none.
local tablex = require("pl.tablex")

local adjustment = {}

local full_quality = 20

-- Why the game does not let the item be changed any more, in a word, or nil when it does.
function adjustment.lock_of(item)
	return item.corrupted and "corrupted" or item.mirrored and "mirrored" or item.sanctified and "sanctified" or nil
end

-- Whether the owner can still change the item after buying it.
function adjustment.can_change(item)
	return not adjustment.lock_of(item)
end

-- Only weapons and armour: PoB's flasks and charms have a quality too.
local function takes_quality(item)
	return item.base.quality and not item.base.flask and not item.base.charm
end

-- Raises the quality. Returns it before and after, or nil when it stays.
local function raise_quality(item)
	local before = item.quality or 0
	if not takes_quality(item) or before >= full_quality then
		return nil
	end
	item.quality = full_quality
	return { before = before, after = full_quality }
end

-- How many anoints the item can have.
function adjustment.anoint_limit(item)
	if not item.canBeAnointed and item.base.type ~= "Amulet" then
		return 0
	end
	return item.canHaveFourEnchants and 4 or item.canHaveThreeEnchants and 3 or item.canHaveTwoEnchants and 2 or 1
end

-- The passive skill that an enchantment allocates, if it is an anoint.
local function anointed_passive(mod_line)
	return mod_line.line:match("^Allocates (.+)$")
end

-- The enchantments of the item that are anoints, and the passive skills they allocate.
local function anoints_of(item)
	local lines = tablex.filter(item.enchantModLines, anointed_passive)
	return lines, tablex.imap(anointed_passive, lines)
end

local function without_anoints(mod_lines)
	return tablex.filter(mod_lines, function(mod_line)
		return not anointed_passive(mod_line)
	end)
end

-- Replaces the anoints with those of the equipped item, as many as fit. Returns the
-- passive skills they allocate, or nil when it has the same ones already, in any order.
-- When `keep` is true, the item keeps its own anoints.
local function copy_anoint(item, equipped, keep)
	if keep or not equipped then
		return nil
	end
	local limit = adjustment.anoint_limit(item)
	local lines, passives = anoints_of(equipped)
	lines, passives = tablex.sub(lines, 1, limit), tablex.sub(passives, 1, limit)
	local _, own_passives = anoints_of(item)
	if #lines == 0 or tablex.compare_no_order(passives, own_passives) then
		return nil
	end
	local others = without_anoints(item.enchantModLines)
	-- A copy, since PoB writes in the lines of an item which item they are from.
	item.enchantModLines = tablex.insertvalues(others, tablex.deepcopy(lines))
	return passives
end

-- Gives the item exactly those anoints, by the names of the passive skills. Returns the message
-- of what is wrong, if anything: an item that takes none does not take an empty list either. The
-- item has to be read again to count them.
function adjustment.set_anoints(item, passives)
	local limit = adjustment.anoint_limit(item)
	if limit == 0 then
		return "it cannot be anointed"
	elseif #passives > limit then
		return "it takes at most " .. limit
	end
	item.enchantModLines = without_anoints(item.enchantModLines)
	for _, passive in ipairs(passives) do
		table.insert(item.enchantModLines, { enchant = true, line = "Allocates " .. passive })
	end
end

-- The passive skills that the anoints of the item allocate.
function adjustment.anoints(item)
	local _, passives = anoints_of(item)
	return passives
end

-- Changes the item, given the one in its slot, if any, and whether it keeps its own anoint.
-- Returns what changed (`anoint` and `quality`), or nil when nothing did.
function adjustment.apply(item, equipped, keep_anoint)
	if not adjustment.can_change(item) then
		return nil
	end
	local adjusted = { anoint = copy_anoint(item, equipped, keep_anoint), quality = raise_quality(item) }
	if not next(adjusted) then
		return nil
	end
	item:BuildModList()
	return adjusted
end

return adjustment
