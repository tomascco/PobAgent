local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local search_all, output_of = trade_site.search_all, trade_site.output_of
local handmade_box, by_seller, rolled_mod = trade_site.handmade_box, trade_site.by_seller, trade_site.rolled_mod

after_each(support.clean_up)

-- An implicit mod as the site gives it.
local function implicit_mod(line, hash)
	return { description = line, domain = "implicit", hash = "stat.implicit.stat_" .. hash, mods = { { level = 1 } } }
end

-- A ring with no implicit mod and those explicit ones.
local function ring(id, explicit_mods)
	return trade_site.listing(id, { implicitMods = {}, explicitMods = explicit_mods })
end

local leech = "Leech 6% of [Physical] [Attack] Damage as Life"
local mana = rolled_mod("+50 to maximum Mana", 1050105434, "Medved's", 65)
local two_affixes = rolled_mod(leech, 2557965901, "of Decay", 45)
table.insert(two_affixes.mods, { name = "of the Locust", tier = "S4", level = 21 })
local without_mods = rolled_mod("+4 to Strength", 4080418644, "of the Brute")
without_mods.mods = nil

local rolled = {
	ring("rolled", {
		rolled_mod("+136 to maximum [Life]", 3299347043, "Virile", 54),
		rolled_mod("+37% to [Resistances|Fire Resistance]", 3372524247, "of Magma", 71),
	}),
	-- PoB has two mods of this name, for gloves at level 21 and for hand wraps at level 1.
	ring("level 21", { rolled_mod(leech, 2557965901, "of the Locust", 21) }),
	ring("level 1", { rolled_mod(leech, 2557965901, "of the Locust") }),
	-- And seven of this one, all of the same level.
	ring("with life", { mana, rolled_mod("+60 to maximum Life", 3299347043, "Medved's", 65) }),
	ring("with armour", { mana, rolled_mod("20% increased Armour", 1062208444, "Medved's", 65) }),
	ring("alone", { mana }),
	-- PoB has mods with only the first line and one with both, and none of this level.
	ring("hybrid", {
		rolled_mod("+1 to Level of all [Melee] Skills", 9187492, "of Dueling", 30),
		rolled_mod("+11% to [Quality] of all Skills", 3655769732, "of Dueling", 30),
	}),
	ring("two affixes", { two_affixes }),
	ring("unmatched", {
		rolled_mod("+50 to maximum Life", 3299347043, "of Nothing", 54), rolled_mod("+5 to Spirit", 1, "Virile", 54),
		{ description = "+30 to maximum Mana" }, rolled_mod("+3 to Level of all Minion Skills", 1), without_mods,
	}),
	-- PoB has mods with these hashes and an empty affix name, of unique items and of corruption.
	ring("unnamed", {
		rolled_mod("+50 to maximum Life", 3299347043), rolled_mod("20% increased Armour", 1062208444, "", 1),
	}),
}
local others = {
	trade_site.listing("unique", { rarity = "Unique", implicitMods = {},
		explicitMods = { rolled_mod("+50 to maximum Life", 3299347043) } }),
	trade_site.listing("marked", {
		implicitMods = { implicit_mod(
			"+25% to [Resistances|Cold Resistance]\n+26% to [Resistances|Cold Resistance]", 4220027924) },
		enchantMods = { rolled_mod("+20 to maximum Life", 3299347043, "Virile", 54) },
		runeMods = { rolled_mod("+21 to maximum Life\n+22 to maximum Life", 3299347043, "Virile", 54) },
		explicitMods = {
			rolled_mod("+23 to maximum Life", 3299347043, "Virile", 54, { fractured = true }),
			rolled_mod("+24 to maximum Life\n+25 to maximum Life", 3299347043, "Virile", 54, { desecrated = true }),
			rolled_mod("+26 to maximum Life", 3299347043, "Virile", 54, { crafted = true }),
		},
	}),
	-- Beyond the range of the base, as in some corrupted items, and a mod that is not of the base.
	trade_site.listing("implicits", { explicitMods = {}, implicitMods = {
		implicit_mod("+36% to [Resistances|Cold Resistance]", 4220027924), implicit_mod("+50 to maximum Life", 3299347043),
	} }),
	trade_site.listing("magic", { rarity = "Magic", name = "", typeLine = "Healthy Iron Ring of Doom",
		baseType = "Iron Ring", explicitMods = {},
		implicitMods = { implicit_mod("Adds 1 to 4 [Physical] Damage to [Attack|Attacks]", 3032590688) } }),
}
-- Unique items, whose explicit mods have no affix name. The values are none of those that PoB
-- lists for the item.
local function unique(id, name, base, explicit_mods)
	return trade_site.listing(id, {
		rarity = "Unique", name = name, typeLine = base, baseType = base, implicitMods = {}, explicitMods = explicit_mods,
	})
end
local nameless = unique("nameless", nil, "Solar Amulet", {
	rolled_mod("+3 to Level of all Fire Skills", 599749213, ""),
})
-- Without this it has the default name of the listings.
nameless.item.name = nil
local amulets = {
	unique("fireflower", "Fireflower", "Solar Amulet", {
		rolled_mod("+5 to Level of all [Fire|Fire] Skills", 599749213, ""),
		rolled_mod("55% increased Mana Regeneration Rate", 789117908, ""),
		rolled_mod("Take 90 Fire Damage when you Ignite an Enemy", 2518598473),
		rolled_mod("9% reduced [ItemRarity|Rarity of Items] found", 3917489142, "", nil, { mutated = true }),
		-- Not on this item, the same words as one that is but another hash, and none.
		rolled_mod("+50 to maximum Life", 3299347043, ""), rolled_mod("+3 to Level of all Fire Skills", 1, ""),
		{ description = "+4 to Level of all Fire Skills" },
	}),
	unique("unknown", "Fireflour", "Solar Amulet", { rolled_mod("+3 to Level of all Fire Skills", 599749213, "") }),
	nameless,
	trade_site.listing("rare", { name = "Fireflower", typeLine = "Solar Amulet", implicitMods = {},
		explicitMods = { rolled_mod("+3 to Level of all Fire Skills", 599749213, "") } }),
}
-- PoB has lines of this item with the same stat and other tags, for its older variants.
local foci = {
	unique("ambiguous", "Rathpith Globe", "Sacred Focus", {
		rolled_mod("Non-Channelling Spells cost an additional 6% of your maximum Life", 1920747151, ""),
	}),
}
-- PoB makes the text of this one from its mods, without their tags.
local hearts = {
	unique("generated", "Heart of the Well", "Diamond", {
		rolled_mod("+1% to Maximum [Resistances|Fire Resistance]", 4095671657, "", nil, { desecrated = true }),
		rolled_mod("+50 to maximum Life", 3299347043, "", nil, { desecrated = true }),
	}),
}
-- PoB's base says "Has (1-3) Charm Slot".
local belt = trade_site.listing("plural", { typeLine = "Double Belt", explicitMods = {},
	implicitMods = { implicit_mod("Has 3 [Charm] Slots", 1416292992) } })

describe("the text of a listing", function()
	local listings

	-- The lines of the mods in the text of an item.
	local function mod_lines(item)
		return item:match("Implicits: %d+\n(.*)$")
	end

	local function mods_of(id)
		return mod_lines(listings[id].item)
	end

	lazy_setup(function()
		listings = {}
		for _, result in ipairs(search_all({
			{ handmade_box(rolled) }, { handmade_box(others) }, { handmade_box({ belt }), fields = '"slot": "Belt"' },
			{ handmade_box(amulets), fields = '"slot": "Amulet", "unique": "Fireflower"' },
			{ handmade_box(foci), fields = '"slot": "Weapon 2", "unique": "Rathpith Globe"' },
			{ handmade_box(hearts), fields = '"slot": "Jewel 61419", "special": {"itemName": "Heart of the Well"}' },
		})) do
			tablex.update(listings, by_seller(output_of(result)))
		end
	end)

	it("has the tags that PoB gives to the mod with the same stat hash and affix name", function()
		assert.are.equal("{tags:resource,life}+136 to maximum Life\n"
			.. "{tags:elemental_resistance,fire_resistance,elemental,fire,resistance}+37% to Fire Resistance",
			mods_of("rolled"))
	end)

	it("has the tags of the mod with the level that the site says when others have the same name", function()
		assert.are.equal("{tags:resource,life,physical,attack}Leech 6% of Physical Attack Damage as Life",
			mods_of("level 21"))
		assert.are.equal("{tags:resource,life}Leech 6% of Physical Attack Damage as Life", mods_of("level 1"))
	end)

	it("has the tags of the mod whose other lines are on the item when the level is the same too", function()
		assert.are.equal("{tags:resource,life,mana}+50 to maximum Mana", mods_of("with life"):match("^[^\n]*"))
		assert.are.equal("{tags:defences,resource,mana,armour}+50 to maximum Mana",
			mods_of("with armour"):match("^[^\n]*"))
	end)

	it("has only the tags of all the mods that the site's answer fits when nothing tells which it is", function()
		assert.are.equal("{tags:resource,mana}+50 to maximum Mana", mods_of("alone"))
	end)

	it("has the tags of every affix that a line is from, none twice", function()
		assert.are.equal("{tags:resource,life,physical,attack}Leech 6% of Physical Attack Damage as Life",
			mods_of("two affixes"))
	end)

	it("has the tags of the mod with the most lines on the item when others have only some of them", function()
		assert.are.equal("{tags:attack,gem}+1 to Level of all Melee Skills", mods_of("hybrid"):match("^[^\n]*"))
	end)

	it("has no tags for an explicit mod without an affix name, and the listing is judged", function()
		assert.are.equal("+50 to maximum Life\n20% increased Armour", mods_of("unnamed"))
		assert.are.equal("+50 to maximum Life", mods_of("unique"))
		assert.is_number(listings.unique.gainPercent)
	end)

	it("has the tags that PoB gives to the mod of the unique item with the same stat hash", function()
		assert.are.equal(table.concat({
			"{tags:elemental,fire,gem}+5 to Level of all Fire Skills",
			"{tags:resource,mana}55% increased Mana Regeneration Rate",
			"{tags:elemental_damage,damage,elemental,fire}Take 90 Fire Damage when you Ignite an Enemy",
			"{tags:drop}{mutated}9% reduced Rarity of Items found",
			"+50 to maximum Life", "+3 to Level of all Fire Skills", "+4 to Level of all Fire Skills",
		}, "\n"), mods_of("fireflower"))
		assert.are.equal("+3 to Level of all Fire Skills", mods_of("unknown"))
		assert.are.equal("+3 to Level of all Fire Skills", mods_of("rare"))
	end)

	it("has no tags for a mod of a unique item that the site gives no name for, and the others are judged", function()
		assert.are.equal("+3 to Level of all Fire Skills", mods_of("nameless"))
		assert.is_number(listings.fireflower.gainPercent)
	end)

	it("has the tags of PoB's mod when PoB makes the text of the unique item from its mods", function()
		assert.are.equal("{tags:elemental_resistance,fire_resistance,elemental,fire,resistance}{desecrated}"
			.. "+1% to Maximum Fire Resistance\n{desecrated}+50 to maximum Life", mods_of("generated"))
	end)

	it("has only the tags of all the lines of the unique item that the stat hash fits", function()
		assert.are.equal("{tags:resource,life,caster}Non-Channelling Spells cost an additional 6% of your maximum Life",
			mods_of("ambiguous"))
	end)

	it("has no tags for a mod that matches nothing, and the listing is judged", function()
		assert.are.equal("+50 to maximum Life\n+5 to Spirit\n+30 to maximum Mana\n+3 to Level of all Minion Skills\n"
			.. "+4 to Strength", mods_of("unmatched"))
		assert.is_number(listings.unmatched.gainPercent)
	end)

	it("keeps the marks of a mod, tags each of its lines, and tags no enchantment and no rune", function()
		assert.are.equal(table.concat({
			"{enchant}+20 to maximum Life",
			"{enchant}{rune}+21 to maximum Life",
			"+22 to maximum Life",
			"{tags:cold_resistance,elemental_resistance,elemental,cold,resistance}+25% to Cold Resistance",
			"{tags:cold_resistance,elemental_resistance,elemental,cold,resistance}+26% to Cold Resistance",
			"{tags:resource,life}{fractured}+23 to maximum Life",
			"{tags:resource,life}{desecrated}+24 to maximum Life",
			"{tags:resource,life}+25 to maximum Life",
			"{tags:resource,life}{crafted}+26 to maximum Life",
		}, "\n"), mods_of("marked"))
	end)

	it("has the tags that PoB gives to each implicit mod of the base", function()
		assert.are.equal("{tags:cold_resistance,elemental_resistance,elemental,cold,resistance}+36% to Cold Resistance\n"
			.. "+50 to maximum Life", mods_of("implicits"))
		assert.are.equal("{tags:physical_damage,damage,physical,attack}Adds 1 to 4 Physical Damage to Attacks",
			mods_of("magic"))
		assert.are.equal("{tags:charm}Has 3 Charm Slots", mods_of("plural"))
	end)

	it("has the tags of every mod of the recorded responses that has any in PoB's files", function()
		local results = search_all({
			{ trade_site.recorded_box("ring") },
			{ trade_site.recorded_box("weapon"), fields = '"slot": "Weapon 1"' },
			{ trade_site.recorded_box("corrupted-ring") },
		})
		local tagged, untagged = 0, {}
		for _, result in ipairs(results) do
			for _, listing in ipairs(output_of(result).listings) do
				for line in mod_lines(listing.item):gmatch("[^\n]+") do
					if line:find("^{tags:[%l_,]+}") then
						tagged = tagged + 1
					elseif not line:find("^{enchant}") and not line:find("Corrupted$") then
						untagged[line:gsub("^{%l+}", ""):gsub("%d+", "#", 1)] = true
					end
				end
			end
		end
		-- PoB's files have these mods, and no tag for any of them. The mana is of the affix that
		-- gives more Spell Damage too: PoB has tags for another of its name and level.
		assert.are.same({
			["#% more Spell Damage"] = true,
			["+# to maximum Mana"] = true,
			["#% increased Cast Speed"] = true,
			["Gain #% of Elemental Damage as Extra Cold Damage"] = true,
			["+#% to Maximum Quality"] = true,
			["#% increased Explicit Resistance Modifier magnitudes"] = true,
		}, untagged)
		assert.are.equal(190, tagged)
	end)
end)
