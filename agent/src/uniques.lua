-- PoB's unique items, by their names.
-- luacheck: globals data new sanitiseText

local uniques = {}

-- The name of a unique item, the first line of its text in PoB's files, as the trade site
-- writes it.
local function site_name_of(text)
	return text:match("^%s*([^\n]*)")
end

-- The name as PoB writes it in an item: without the letters that it cannot show.
function uniques.title_of(text)
	return sanitiseText(site_name_of(text))
end

-- PoB's item for the text, with the lines of all of its variants and the base of the current
-- one, or nil when PoB does not know its base.
local function read(text)
	local item = new("Item"):Item(text, "UNIQUE", true)
	return item.base and item or nil
end

-- PoB's unique item with the name, written as the trade site does or as PoB does. Returns it,
-- its name as the site writes it and whether PoB makes its text from its mods, or nil when PoB
-- does not know it.
function uniques.find(name)
	local title = sanitiseText(name)
	for kind, texts in pairs(data.uniques) do
		for _, text in ipairs(texts) do
			local item = uniques.title_of(text) == title and read(text)
			if item then
				return item, site_name_of(text), kind == "generated"
			end
		end
	end
	return nil
end

-- The names of the unique items that fit the slot, in order.
function uniques.names_for(items_tab, slot)
	local names = {}
	for _, texts in pairs(data.uniques) do
		for _, text in ipairs(texts) do
			local item = read(text)
			if item and items_tab:IsItemValidForSlot(item, slot) then
				names[#names + 1] = site_name_of(text)
			end
		end
	end
	table.sort(names)
	return names
end

return uniques
