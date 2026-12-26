-- Changes PoB's item of a listing as the owner does after buying it, so that it is judged
-- as it will be worn. PoB's own functions for this do not fit: NormaliseQuality changes
-- sanctified items and leaves at 0% those sold without a quality, and
-- CopyAnointsAndAugments copies every enchantment, also those of a corruption, and erases
-- the listing's when the equipped item has none.
local tablex = require("pl.tablex")

local adjustment = {}

local full_quality = 20

local function can_change(item)
	return not (item.corrupted or item.mirrored or item.sanctified)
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
local function anoint_limit(item)
	if not item.canBeAnointed and item.base.type ~= "Amulet" then
		return 0
	end
	return item.canHaveFourEnchants and 4 or item.canHaveThreeEnchants and 3 or item.canHaveTwoEnchants and 2 or 1
end

-- The passive skill that an enchantment allocates, if it is an anoint.
local function anointed_passive(mod_line)
	return mod_line.line:match("^Allocates (.+)$")
end

-- Replaces the anoints with those of the equipped item, as many as fit. Returns the
-- passive skills they allocate, or nil when nothing changes.
local function copy_anoint(item, equipped)
	local copied = tablex.filter(equipped and equipped.enchantModLines or {}, anointed_passive)
	copied = tablex.sub(copied, 1, anoint_limit(item))
	local passives = tablex.imap(anointed_passive, copied)
	if #copied == 0 or tablex.deepcompare(passives, tablex.imap(anointed_passive,
		tablex.filter(item.enchantModLines, anointed_passive))) then
		return nil
	end
	local others = tablex.filter(item.enchantModLines, function(mod_line)
		return not anointed_passive(mod_line)
	end)
	-- A copy, since PoB writes in the lines of an item which item they are from.
	item.enchantModLines = tablex.insertvalues(others, tablex.deepcopy(copied))
	return passives
end

-- Changes the item, given the one in its slot, if any. Returns what changed (`anoint` and
-- `quality`), or nil when nothing did.
function adjustment.apply(item, equipped)
	if not can_change(item) then
		return nil
	end
	local adjusted = { anoint = copy_anoint(item, equipped), quality = raise_quality(item) }
	if not next(adjusted) then
		return nil
	end
	item:BuildModList()
	return adjusted
end

return adjustment
