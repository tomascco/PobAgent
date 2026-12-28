-- Writes PoB's tags in the text of the listings. PoB makes that text from the site's answer
-- and leaves them out, but jewels such as Pale Sovereign's Demand count the equipped items by
-- the tags of their mods. The tags come from what the site says of each mod, never from its words.
-- Here a `site_mod` is a mod of an item as the site gives it, and a `mod` is one of PoB's files.
-- luacheck: globals data
local stringx = require("pl.stringx")
local tablex = require("pl.tablex")
local json = require("json")
local mod_sources = require("mod_sources")
local uniques = require("uniques")

local mod_tags = {}

-- The key of PoB's mods with the stat hash and the affix name.
local function key_of(hash, affix_name)
	return hash .. " " .. affix_name
end

local function index_mods(mod_files)
	local index = {}
	mod_sources.each_affix(mod_files, function(mod)
		for hash in pairs(mod.tradeHashes) do
			local key = key_of(hash, mod.affix)
			index[key] = index[key] or {}
			table.insert(index[key], mod)
		end
	end)
	return index
end

-- The stat hash of a mod as PoB writes it, or nil when the site gives none.
function mod_tags.hash_of(site_mod)
	return type(site_mod.hash) == "string" and tonumber(site_mod.hash:match("stat_(%d+)")) or nil
end

-- The affixes that a mod of the item is from, more than one when they have the same stat: each
-- with its `name`, its `level` and the stat `hash` of the mod. One without a name is left out:
-- PoB has many mods with an empty name, and nothing says which of them it is.
local function affixes_of(site_mod)
	local hash = mod_tags.hash_of(site_mod)
	if not hash or not json.is_array(site_mod.mods) then
		return {}
	end
	local affixes = {}
	for _, affix in ipairs(site_mod.mods) do
		if type(affix.name) == "string" and affix.name ~= "" then
			-- The site leaves the level out when it is 1.
			affixes[#affixes + 1] = { hash = hash, name = affix.name, level = tonumber(affix.level) or 1 }
		end
	end
	return affixes
end

-- The stat hashes that the item has from the affixes of each name, as a set.
local function hashes_by_name(site_mods)
	local hashes = {}
	for _, site_mod in ipairs(site_mods) do
		for _, affix in ipairs(affixes_of(site_mod)) do
			hashes[affix.name] = hashes[affix.name] or {}
			hashes[affix.name][affix.hash] = true
		end
	end
	return hashes
end

-- The mods that pass the test, or all of them when none does.
local function narrow(mods, test)
	local passed = tablex.filter(mods, test)
	return #passed > 0 and passed or mods
end

-- How many stats a mod has, or 0 when one of them is not in the set of hashes.
local function count_stats(mod, hashes)
	local count = 0
	for hash in pairs(mod.tradeHashes) do
		if not hashes[hash] then
			return 0
		end
		count = count + 1
	end
	return count
end

-- The tags that all of the lists have.
local function shared_tags(lists)
	return tablex.filter(lists[1] or {}, function(tag)
		return tablex.find_if(lists, function(list)
			return not tablex.find(list, tag)
		end) == nil
	end)
end

-- The tags that all of PoB's mods have.
local function tags_of_all(mods)
	return shared_tags(tablex.imap(function(mod)
		return mod.modTags
	end, mods))
end

-- The tags of PoB's mod for the affix. Some mods have the same hash and name: the level tells
-- them apart, or else their other stats, which have to be on the item: a mod with more of them
-- wins over one with only some. When neither does, only the tags that all of them have are
-- certain.
local function affix_tags(index, affix, item_hashes)
	local mods = index[key_of(affix.hash, affix.name)] or {}
	mods = narrow(mods, function(mod)
		return mod.level == affix.level
	end)
	local hashes = item_hashes[affix.name]
	-- Stays 0, and keeps all of them, when no mod has all of its stats on the item.
	local most = 0
	for _, mod in ipairs(mods) do
		most = math.max(most, count_stats(mod, hashes))
	end
	mods = tablex.filter(mods, function(mod)
		return count_stats(mod, hashes) == most
	end)
	return tags_of_all(mods)
end

-- The tags of an explicit mod: those of each affix that it is from.
local function explicit_tags(index, site_mod, item_hashes)
	local tags = {}
	for _, affix in ipairs(affixes_of(site_mod)) do
		for _, tag in ipairs(affix_tags(index, affix, item_hashes)) do
			if not tablex.find(tags, tag) then
				tags[#tags + 1] = tag
			end
		end
	end
	return tags
end

-- What gives the tags of an explicit mod of a unique item, by the name of the item: those that
-- PoB gives to the line of that item with the same stat hash, or that all of them share when
-- there are more, as in the older variants of the item. PoB makes the text of some items, such as
-- Heart of the Well, from its mods and leaves the tags out: theirs are those of the mods.
local function unique_tagger(mod_files)
	local mods_by_wording = mod_sources.mods_by_wording(mod_files)
	local lists_by_name = {}
	-- The lists of tags of the lines of the item, by stat hash.
	local function lists_of(name)
		local lists = {}
		local item, _, is_generated = uniques.find(name)
		for _, mod_line in ipairs(item and item.explicitModLines or {}) do
			for hash, mods in pairs(mods_by_wording[mod_sources.wording_of(mod_line.line)] or {}) do
				lists[hash] = lists[hash] or {}
				table.insert(lists[hash], is_generated and tags_of_all(mods) or mod_line.modTags or {})
			end
		end
		return lists
	end
	return function(name, site_mod)
		lists_by_name[name] = lists_by_name[name] or lists_of(name)
		return shared_tags(lists_by_name[name][mod_tags.hash_of(site_mod)] or {})
	end
end

-- The tags of an implicit mod: those that PoB gives to the one of the base with the same stat
-- hash. Some bases share their name, and each has its own implicits.
local function implicit_tags(hashes_of_line, site_mod, item)
	local hash = mod_tags.hash_of(site_mod)
	local lists = {}
	for _, base in ipairs(hash and data.itemBasesByName[item.baseType or item.typeLine] or {}) do
		for index, line in ipairs(base.implicitLines) do
			if hashes_of_line[line] and hashes_of_line[line][hash] then
				lists[#lists + 1] = base.implicitModTypes and base.implicitModTypes[index] or {}
			end
		end
	end
	return shared_tags(lists)
end

-- How many lines PoB writes for the mods of one kind.
local function count_lines(site_mods)
	local count = 0
	for _, site_mod in ipairs(site_mods or {}) do
		count = count + 1 + stringx.count(site_mod.description, "\n")
	end
	return count
end

-- What writes the tags, given PoB's files of mod_sources: a function that takes the text that
-- PoB made of an item and the item as the site gave it, and returns the text with the tags.
-- PoB must have started.
function mod_tags.writer(mod_files)
	local index = index_mods(mod_files)
	local hashes_of_line = mod_sources.hashes_of_lines(mod_files)
	local unique_tags = unique_tagger(mod_files)
	return function(text, item)
		local lines = stringx.split(text, "\n")
		-- PoB writes the enchantments, the runes, the implicit mods and the explicit ones.
		local position = 1 + count_lines(item.enchantMods) + count_lines(item.runeMods)
			+ tablex.find_if(lines, function(line)
				return line:find("^Implicits: ")
			end)
		local function write(site_mods, tags_of)
			for _, site_mod in ipairs(site_mods or {}) do
				local tags = tags_of(site_mod)
				local next_position = position + count_lines({ site_mod })
				if #tags > 0 then
					-- PoB reads each line of a mod as a mod of its own.
					for line = position, next_position - 1 do
						lines[line] = "{tags:" .. table.concat(tags, ",") .. "}" .. lines[line]
					end
				end
				position = next_position
			end
		end
		write(item.implicitMods, function(site_mod)
			return implicit_tags(hashes_of_line, site_mod, item)
		end)
		local item_hashes = hashes_by_name(item.explicitMods or {})
		write(item.explicitMods, function(site_mod)
			-- The site gives no affix name for the mods that only the unique item has.
			if item.rarity == "Unique" and #affixes_of(site_mod) == 0 then
				return unique_tags(item.name, site_mod)
			end
			return explicit_tags(index, site_mod, item_hashes)
		end)
		return table.concat(lines, "\n")
	end
end

return mod_tags
