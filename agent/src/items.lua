-- Reads items with PoB, and finds, adds and takes out the mods of one.
-- luacheck: globals new itemLib StripEscapes
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")
local checks = require("checks")

local items = {}

-- PoB's lists of the mods that a change can add and take out.
local mod_lists = { "enchantModLines", "implicitModLines", "explicitModLines" }

-- PoB's item for the text, or nil when PoB does not know its base.
function items.read(text)
	local ok, item = pcall(function()
		return new("Item"):Item(text)
	end)
	return ok and item.base and item or nil
end

-- The slot that the request names, as `trade` names them, or nil and the error. `place` is the
-- name of the field in the request, such as "slot" or "changes[0].slot". `is_selectable(slot)` tells
-- the slots that it may name, those that PoB shows when it is not given.
function items.find_slot(items_tab, name, place, is_selectable)
	local names = {}
	for _, slot in ipairs(items_tab.orderedSlots) do
		if (is_selectable or slot.shown)(slot) then
			if slot.slotName == name then
				return slot
			end
			names[#names + 1] = slot.slotName
		end
	end
	return checks.invalid("unknown '" .. place .. "' '" .. name .. "', or not one that the build has; slots: "
		.. table.concat(names, ", "))
end

-- Whether the slot is of a weapon set that the build has, but not of the given one. A jewel socket
-- that its weapon does not have is inactive, and what PoB keeps in it does not count.
function items.is_in_other_set(items_tab, slot, weapon_set)
	return slot.weaponSet ~= nil and slot.weaponSet ~= weapon_set
		and slot.weaponSet <= items_tab:GetWeaponSetCount() and not slot.inactive
end

-- A new item from what the item has now, as PoB does when it saves a build: some mods change
-- others, and PoB only works it out while it reads them. It has the same `id`.
function items.reread(item)
	-- Without the affixes that a crafted item has besides its mods: when there are more than fit,
	-- PoB makes the mods again from them, and the changes would be lost.
	local stripped = setmetatable({ prefixes = {}, suffixes = {} }, { __index = item })
	local copy = assert(items.read(stripped:BuildRaw()), "PoB cannot read its own item")
	copy.id = item.id
	return copy
end

-- The line as PoB shows it, with the value that it rolled.
local function shown(mod_line)
	return StripEscapes(itemLib.formatModLine(mod_line, false, true) or mod_line.line)
end

-- The mods that count in the item, but those of its runes: each with its `line`, as PoB shows it,
-- PoB's `mod_line` and the `list` that has it.
function items.mods_of(item)
	local mods = {}
	for _, name in ipairs(mod_lists) do
		for _, mod_line in ipairs(item[name]) do
			if not mod_line.disabled and item:CheckModLineVariant(mod_line) then
				mods[#mods + 1] = { line = shown(mod_line), mod_line = mod_line, list = item[name] }
			end
		end
	end
	return mods
end

-- The mods of its runes, in the same form but without a `list`: they go with the rune. Those of
-- the bonded kind, which PoB shows even when they do nothing, are left out.
function items.rune_mods_of(item)
	return tablex.imap(function(mod_line)
		return { line = shown(mod_line), mod_line = mod_line }
	end, tablex.filter(item.runeModLines, function(mod_line)
		return not mod_line.bonded and not mod_line.line:find("^Bonded: ")
	end))
end

local function lines_of(mods)
	return tablex.imap(function(mod)
		return mod.line
	end, mods)
end

-- The lines of the mods that PoB does not understand, and so does not count.
local function unread_lines(item)
	return lines_of(tablex.filter(items.mods_of(item), function(mod)
		return mod.mod_line.extra
	end))
end

-- The warning of the lines of the item that PoB does not understand, or nil when there is none.
-- `place` is the name of the field in the request that has the item, such as "changes[0].item".
function items.unread_warning(item, place)
	local unread = unread_lines(item)
	if #unread > 0 then
		return "PoB does not understand, and does not count, these lines of " .. item.name .. " in '" .. place .. "': "
			.. table.concat(unread, " | ")
	end
end

-- Takes out the mod that has the text, as PoB shows it or as its item text writes it. The line of
-- a rune counts as one that has the text, but it is not taken out. Returns the line, or nil and
-- why not. The item has to be read again to count the change.
function items.remove_mod(item, text)
	local mods = tablex.insertvalues(items.mods_of(item), items.rune_mods_of(item))
	local found = tablex.filter(mods, function(mod)
		return mod.line:lower():find(text:lower(), 1, true) or mod.mod_line.line:lower():find(text:lower(), 1, true)
	end)
	if #found ~= 1 then
		local candidates = lines_of(#found == 0 and mods or found)
		return nil, (#found == 0 and "matches no mod" or "matches more than one mod") .. " of " .. item.name
			.. (#candidates > 0 and ": " .. table.concat(candidates, " | ") or ", which has none")
	end
	local list = found[1].list
	if not list then
		return nil, "matches only the line of a rune of " .. item.name .. ", which 'runes' changes: " .. found[1].line
	end
	table.remove(list, tablex.find(list, found[1].mod_line))
	return found[1].line
end

-- The implicit and explicit mods that count in the item: each with its `line`, as PoB shows it, and
-- the `item` without it. The item given stays as it is.
function items.without_each_mod(item)
	local work = items.reread(item)
	local mods = tablex.filter(items.mods_of(work), function(mod)
		return mod.list ~= work.enchantModLines
	end)
	return tablex.imap(function(mod)
		local position = tablex.find(mod.list, mod.mod_line)
		table.remove(mod.list, position)
		local without = items.reread(work)
		table.insert(mod.list, position, mod.mod_line)
		return { line = mod.line, item = without }
	end, mods)
end

-- The item with one more mod, as add_mod() takes it, or nil when PoB does not understand it. The
-- item given stays as it is.
function items.with_mod(item, text)
	local work = items.reread(item)
	return items.add_mod(work, text) and items.reread(work) or nil
end

-- Adds the mod with the text, which may have PoB's marks, such as {tags:life}. Returns its line,
-- or nil when PoB does not understand it. The item has to be read again to count the change.
function items.add_mod(item, text)
	local sample = items.read("Rarity: RARE\nSample\n" .. item.baseName .. "\nImplicits: 0\n" .. text)
	local mods = sample and items.mods_of(sample) or {}
	-- What PoB takes for something else, such as "Corrupted", is not in the mods.
	local count = 0
	for _, mod in ipairs(mods) do
		count = count + 1 + stringx.count(mod.line, "\n")
	end
	if count == 0 or count ~= #stringx.splitlines(stringx.strip(text)) or #unread_lines(sample) > 0 then
		return nil
	end
	for _, mod in ipairs(mods) do
		-- Without a range: one makes PoB scale the other mods of an item that has their final values.
		mod.mod_line.line, mod.mod_line.range = mod.line, nil
		for _, name in ipairs(mod_lists) do
			if mod.list == sample[name] then
				table.insert(item[name], mod.mod_line)
			end
		end
	end
	return table.concat(lines_of(mods), "\n")
end

return items
