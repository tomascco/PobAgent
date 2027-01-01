local tablex = require("pl.tablex")
local support = require("support")
local with_item, with_jewel, build_file = support.with_item, support.with_jewel, support.build_file

after_each(support.clean_up)

-- The output of `show`, which must have succeeded.
local function show(args, options)
	local result = support.run(tablex.insertvalues({ "show" }, args), options)
	assert.are.equal(0, result.code, result.stdout .. result.stderr)
	return support.decode(result.stdout)
end

local function item_of(output, slot)
	for _, item in ipairs(output.items) do
		if item.slot == slot then
			return item
		end
	end
	error("no item in slot " .. slot)
end

local function mod_of(item, text)
	for _, mod in ipairs(item.mods) do
		if mod.text == text then
			return mod
		end
	end
end

local function gem_of(output, name)
	for _, group in ipairs(output.gemGroups) do
		for _, gem in ipairs(group.gems) do
			if gem.name == name then
				return gem, group
			end
		end
	end
end

local function passives_of(output, name)
	return tablex.filter(output.passives, function(passive)
		return passive.name == name
	end)
end

local function passive_of(output, name)
	return passives_of(output, name)[1]
end

-- A rare jewel that changes the passives around its socket.
local function time_lost(mods)
	return "Rarity: RARE\nDoom Eye\nTime-Lost Diamond\nRadius: Large\nImplicits: 0\n" .. mods
end

-- A copy of the fixture with more in its configuration, as PoB saves it.
local function with_config(inputs)
	return support.replace(support.fixture_xml, '<ConfigSet id="1">', '<ConfigSet id="1">' .. inputs)
end

describe("pob-agent show", function()
	it("prints every shown slot with an item, and leaves out the empty ones", function()
		local output = show({ support.fixture })
		assert.are.same({ name = "gui-build", mainSkill = "Dark Consequences" }, output.build)
		assert.are.same({
			"Weapon 1", "Weapon 2", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1",
			"Ring 2", "Belt", "Charm 1", "Charm 2", "Flask 1", "Flask 2",
		}, tablex.imap(function(item)
			return item.slot
		end, output.items))

		local ring = item_of(output, "Ring 1")
		assert.are.same("Sorrow Twirl, Sapphire Ring", ring.name)
		assert.are.same("Sapphire Ring", ring.base)
		assert.are.same("RARE", ring.rarity)
		assert.are.equal(77, ring.itemLevel)
		assert.are.equal(0, ring.quality)
		assert.is_false(ring.corrupted)
		assert.are.same({}, ring.runes)
		assert.are.equal(0, ring.freePrefixes)
		assert.are.equal(0, ring.freeSuffixes)
		assert.is_nil(ring.text)

		local helmet = item_of(output, "Helmet")
		assert.are.same("Horror Corona, Ancestral Tiara", helmet.name)
		assert.are.same("Ancestral Tiara", helmet.base)
		assert.are.equal(80, helmet.itemLevel)
		assert.are.equal(20, helmet.quality)
		assert.is_true(helmet.corrupted)
		assert.are.same({ "Greater Storm Rune" }, helmet.runes)

		local body = item_of(output, "Body Armour")
		assert.are.same({ "Greater Iron Rune", "Greater Iron Rune" }, body.runes)

		local weapon = item_of(output, "Weapon 1")
		assert.are.same({ "Hedgewitch Assandra's Rune of Wisdom" }, weapon.runes)

		local magic = item_of(output, "Charm 1")
		assert.are.same("MAGIC", magic.rarity)
		assert.are.equal(0, magic.freePrefixes)
		assert.are.equal(0, magic.freeSuffixes)

		local unique = item_of(output, "Weapon 2")
		assert.are.same("UNIQUE", unique.rarity)
		assert.is_nil(unique.freePrefixes)
		assert.is_nil(unique.freeSuffixes)
	end)

	it("prints each mod with its kind, as PoB shows it, and leaves out bonded rune lines", function()
		local output = show({ support.fixture })

		local weapon = item_of(output, "Weapon 1")
		assert.are.same({
			kind = "rune",
			text = "+1 to Level of all Spell Skills",
		}, mod_of(weapon, "+1 to Level of all Spell Skills"))
		assert.are.same({
			kind = "corrupted",
			text = "+1 to Level of all Fire Spell Skills",
		}, mod_of(weapon, "+1 to Level of all Fire Spell Skills"))
		assert.are.same({
			kind = "implicit",
			text = "Grants Skill: Level 18 Shard of Winter",
		}, mod_of(weapon, "Grants Skill: Level 18 Shard of Winter"))

		local body = item_of(output, "Body Armour")
		assert.are.same({
			kind = "rune",
			text = "36% increased Armour, Evasion and Energy Shield",
		}, mod_of(body, "36% increased Armour, Evasion and Energy Shield"))
		assert.are.equal(8, #body.mods)
		for _, mod in ipairs(body.mods) do
			assert.is_nil(mod.text:find("Bonded", 1, true), mod.text)
		end

		local amulet = item_of(output, "Amulet")
		assert.are.same({
			kind = "anoint",
			text = "Allocates Chakra of Sight",
		}, mod_of(amulet, "Allocates Chakra of Sight"))
		assert.are.same({
			kind = "implicit",
			text = "+12 to Spirit",
		}, mod_of(amulet, "+12 to Spirit"))

		local unique = item_of(output, "Weapon 2")
		for _, mod in ipairs(unique.mods) do
			assert.is_nil(mod.affix, mod.text)
			assert.is_nil(mod.origin, mod.text)
			assert.is_nil(mod.tier, mod.text)
			assert.is_nil(mod.tiers, mod.text)
			assert.is_nil(mod.range, mod.text)
		end
	end)

	it("tells the affix, origin, tier and range of item mods from PoB's data", function()
		local output = show({ support.fixture })

		local ring = item_of(output, "Ring 1")
		assert.are.same({ "implicit", "explicit", "explicit", "explicit", "explicit", "explicit", "explicit" },
			tablex.imap(function(mod)
				return mod.kind
			end, ring.mods))
		assert.are.same({
			kind = "implicit",
			text = "+25% to Cold Resistance",
		}, ring.mods[1])
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "(29-34)% increased Chaos Damage",
			text = "31% increased Chaos Damage",
			tier = 2,
			tiers = 6,
		}, ring.mods[2])
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "+(20-29) to maximum Life",
			text = "+29 to maximum Life",
			tier = 7,
			tiers = 8,
		}, mod_of(ring, "+29 to maximum Life"))

		local ring2 = item_of(output, "Ring 2")
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "Adds (4-6) to (8-11) Physical Damage to Attacks",
			text = "Adds 6 to 9 Physical Damage to Attacks",
			tier = 6,
			tiers = 9,
		}, mod_of(ring2, "Adds 6 to 9 Physical Damage to Attacks"))
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "Adds (14-15) to (22-24) Cold damage to Attacks",
			text = "Adds 15 to 23 Cold damage to Attacks",
			tier = 3,
			tiers = 9,
		}, mod_of(ring2, "Adds 15 to 23 Cold damage to Attacks"))

		local body = item_of(output, "Body Armour")
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "(39-42)% increased Energy Shield\n+(42-49) to maximum Life",
			text = "39% increased Energy Shield",
			tier = 1,
			tiers = 6,
		}, mod_of(body, "39% increased Energy Shield"))
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "(39-42)% increased Energy Shield\n+(42-49) to maximum Life",
			text = "+47 to maximum Life",
			tier = 1,
			tiers = 6,
		}, mod_of(body, "+47 to maximum Life"))
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "normal",
			range = "35% reduced Attribute Requirements",
			text = "35% reduced Attribute Requirements",
			tier = 1,
			tiers = 5,
		}, mod_of(body, "35% reduced Attribute Requirements"))
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "(101-110)% increased Energy Shield",
			text = "102% increased Energy Shield",
			tier = 1,
			tiers = 8,
		}, mod_of(body, "102% increased Energy Shield"))
		-- ColdResist7 is marked as desecrated in the fixture, but PoB's data only has it as a
		-- normal mod, so its origin is normal.
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "normal",
			range = "+(36-40)% to Cold Resistance",
			text = "+39% to Cold Resistance",
			tier = 2,
			tiers = 8,
		}, mod_of(body, "+39% to Cold Resistance"))
		-- The essence of insulation gives this same mod; its copy does not count in the tiers.
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "normal",
			range = "+(31-35)% to Fire Resistance",
			text = "+32% to Fire Resistance",
			tier = 3,
			tiers = 8,
		}, mod_of(body, "+32% to Fire Resistance"))

		local helmet = item_of(output, "Helmet")
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "(80-91)% increased Energy Shield",
			text = "81% increased Energy Shield",
			tier = 2,
			tiers = 7,
		}, mod_of(helmet, "81% increased Energy Shield"))

		local flask = item_of(output, "Flask 1")
		local flask_range = "(85-92)% increased Life Recovered\n"
			.. "Removes 15% of Life Recovered from Mana when used"
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = flask_range,
			text = "85% increased Life Recovered",
			tier = 2,
			tiers = 5,
		}, mod_of(flask, "85% increased Life Recovered"))
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = flask_range,
			text = "Removes 15% of Life Recovered from Mana when used",
			tier = 2,
			tiers = 5,
		}, mod_of(flask, "Removes 15% of Life Recovered from Mana when used"))
	end)

	it("tells the essence origin of a mod that only an essence gives on the base", function()
		local gloves_text = "Rarity: RARE\nDoom Grasp\nBound Cuffs\nCrafted: true\n"
			.. "Suffix: {range:0.5}CriticalMultiplier4\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{range:0.5}(25-29)% increased Critical Damage Bonus"
		local output = show({ build_file(with_item("Gloves", gloves_text)) })
		local gloves = item_of(output, "Gloves")
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "essence",
			range = "(25-29)% increased Critical Damage Bonus",
			text = "27% increased Critical Damage Bonus",
			tier = 1,
			tiers = 1,
		}, gloves.mods[1])
	end)

	it("counts explicit affixes that are not in the item's prefix or suffix headers", function()
		local ring_text = "Rarity: RARE\nDoom Loop\nSapphire Ring\nCrafted: true\n"
			.. "Prefix: {range:0.5}IncreasedLife5\n"
			.. "Suffix: {range:0.5}FireResist6\n"
			.. "Suffix: {range:0}ColdResist4\n"
			.. "Item Level: 80\nImplicits: 0\n"
			.. "{prefix}{range:0.5}+(60-79) to maximum Life\n"
			.. "{suffix}{range:0.5}+(31-35)% to Fire Resistance\n"
			.. "{suffix}{range:0}+(21-25)% to Cold Resistance\n"
			.. "{suffix}{desecrated}{custom}{range:0.25}+(13-17)% to Fire and Chaos Resistances"
		local output = show({ build_file(with_item("Ring 1", ring_text)) })
		local ring = item_of(output, "Ring 1")
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "desecrated",
			range = "+(13-17)% to Fire and Chaos Resistances",
			text = "+14% to Fire and Chaos Resistances",
			tier = 1,
			tiers = 1,
		}, mod_of(ring, "+14% to Fire and Chaos Resistances"))
		assert.are.equal(2, ring.freePrefixes)
		assert.are.equal(0, ring.freeSuffixes)
	end)

	it("tells the bloodmarked origin of a mod that is not in the item's headers", function()
		local ring_text = "Rarity: RARE\nDoom Loop\nSapphire Ring\nCrafted: true\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{fractured}{custom}+1 to Level of all Wind Skill Gems"
		local ring = item_of(show({ build_file(with_item("Ring 1", ring_text)) }), "Ring 1")
		assert.are.same({ {
			affix = "suffix",
			kind = "explicit",
			origin = "bloodmarked",
			range = "+1 to Level of all Wind Skill Gems",
			text = "+1 to Level of all Wind Skill Gems",
			tier = 1,
			tiers = 1,
		} }, ring.mods)
		assert.are.equal(3, ring.freePrefixes)
		assert.are.equal(2, ring.freeSuffixes)
	end)

	it("counts an affix of two lines once when it is not in the item's headers", function()
		local range = "(8-13)% increased Attack Speed\n"
			.. "(8-13)% increased Attack Speed while your Companion is in your Presence"
		local bow_text = "Rarity: RARE\nDoom Bow\nGemini Bow\nCrafted: true\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{desecrated}{custom}{range:0}(8-13)% increased Attack Speed\n"
			.. "{suffix}{desecrated}{custom}{range:0}(8-13)% increased Attack Speed while your Companion is in your "
			.. "Presence"
		local bow = item_of(show({ build_file(with_item("Weapon 1", bow_text)) }), "Weapon 1")
		local explicit = tablex.filter(bow.mods, function(mod)
			return mod.kind == "explicit"
		end)
		assert.are.equal(2, #explicit)
		for _, mod in ipairs(explicit) do
			assert.are.equal("suffix", mod.affix)
			assert.are.equal("desecrated", mod.origin)
			assert.are.equal(range, mod.range)
			assert.are.equal(1, mod.tier)
		end
		assert.are.equal(3, bow.freePrefixes)
		assert.are.equal(2, bow.freeSuffixes)
	end)

	it("tells the origin of a bloodmarked mod that PoB writes with a name", function()
		local belt_text = "Rarity: RARE\nDoom Cord\nDouble Belt\nCrafted: true\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{fractured}{custom}Legacy of Amethyst"
		local belt = item_of(show({ build_file(with_item("Belt", belt_text)) }), "Belt")
		local legacy = mod_of(belt, "Legacy of Amethyst")
		assert.are.equal("suffix", legacy.affix)
		assert.are.equal("bloodmarked", legacy.origin)
		assert.are.equal("Legacy of Amethyst", legacy.range)
		assert.are.equal(1, legacy.tier)
		assert.are.equal(1, legacy.tiers)
		assert.are.equal(2, belt.freeSuffixes)
	end)

	it("counts together the tiers that say the same in other words", function()
		local crossbow_text = "Rarity: RARE\nDoom Bolt\nMakeshift Crossbow\nCrafted: true\n"
			.. "Suffix: GrenadeSkillAdditionalCooldownUse1\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}Grenade Skills have +1 Cooldown Use"
		local crossbow = item_of(show({ build_file(with_item("Weapon 1", crossbow_text)) }), "Weapon 1")
		-- The other one is "Grenade Skills have +2 Cooldown Uses".
		assert.are.same({
			affix = "suffix",
			kind = "explicit",
			origin = "normal",
			range = "Grenade Skills have +1 Cooldown Use",
			text = "Grenade Skills have +1 Cooldown Use",
			tier = 2,
			tiers = 2,
		}, mod_of(crossbow, "Grenade Skills have +1 Cooldown Use"))
	end)

	it("leaves out the origin of a mod that an essence and a desecration give", function()
		local line = "(25-29)% increased Critical Damage Bonus"
		local exe = support.patched_pob("Data/ModVeiled.lua", function(text)
			return support.replace(text, "return {", 'return {\n["TestCriticalMultiplier"] = { type = "Suffix", '
				.. 'affix = "", "' .. line .. '", statOrder = { 1 }, level = 65, group = "Test", '
				.. 'weightKey = { "gloves" }, weightVal = { 1 }, modTags = {}, '
				.. 'tradeHashes = { [3556824919] = { "' .. line .. '" } } },')
		end)
		local gloves_text = "Rarity: RARE\nDoom Grasp\nBound Cuffs\nCrafted: true\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{custom}{range:0.5}" .. line
		local file = build_file(with_item("Gloves", gloves_text))
		assert.are.equal("essence", item_of(show({ file }), "Gloves").mods[1].origin)
		assert.are.same({ {
			affix = "suffix",
			kind = "explicit",
			text = "27% increased Critical Damage Bonus",
		} }, item_of(show({ file }, { exe = exe }), "Gloves").mods)
	end)

	it("leaves out free affixes when marked lines that fit no affix may be of the same one", function()
		local text = "Rarity: RARE\nDoom Bow\nGemini Bow\nCrafted: true\nItem Level: 80\nImplicits: 0\n"
			.. "{suffix}{desecrated}{custom}11% increased Attack Speed"
		local runs = support.run_all(tablex.imap(function(rest)
			return { { "show", build_file(with_item("Weapon 1", text .. rest)) } }
		end, { "", "\n{suffix}{desecrated}{custom}10% increased Attack Speed while your Companion is in your Presence" }))
		for _, result in ipairs(runs) do
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
		end
		assert.are.equal(2, item_of(support.decode(runs[1].stdout), "Weapon 1").freeSuffixes)
		local bow = item_of(support.decode(runs[2].stdout), "Weapon 1")
		assert.is_nil(bow.freePrefixes)
		assert.is_nil(bow.freeSuffixes)
	end)

	it("adds what the item changes of the affix limits to the usual ones", function()
		local text = "Rarity: RARE\nDoom Loop\nDusk Ring\n%sItem Level: 80\nImplicits: 2\n"
			.. "+1 Prefix Modifier allowed\n-1 Suffix Modifier allowed\n{prefix}{range:0.5}+(60-79) to maximum Life"
		local runs = support.run_all(tablex.imap(function(header)
			return { { "show", build_file(with_item("Ring 1", text:format(header))) } }
		end, { "", "Crafted: true\nPrefix: {range:0.5}IncreasedLife5\n" }))
		for _, result in ipairs(runs) do
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
			local ring = item_of(support.decode(result.stdout), "Ring 1")
			assert.are.equal(3, ring.freePrefixes)
			assert.are.equal(2, ring.freeSuffixes)
		end
	end)

	it("includes the weapons of the inactive weapon set, marked so", function()
		local bow_text = "Rarity: RARE\nDoom Bow\nGemini Bow\nItem Level: 80\nImplicits: 0"
		local file = build_file(with_item("Weapon 1 Swap", bow_text))
		local output = show({ file })
		assert.are.equal(15, #output.items)
		local bow = item_of(output, "Weapon 1 Swap")
		assert.are.equal("Doom Bow, Gemini Bow", bow.name)
		assert.is_true(bow.inactive)
		assert.is_nil(item_of(output, "Weapon 1").inactive)

		local only = show({ file, "--slot", "Weapon 1 Swap" })
		assert.are.equal(1, #only.items)
		assert.is_true(only.items[1].inactive)
		assert.is_truthy(only.items[1].text:find("Gemini Bow", 1, true))
	end)

	it("counts only normal tiers, as on a ring's life mod, and prints free affixes", function()
		local ring_text = "Rarity: RARE\nDoom Loop\nSapphire Ring\nCrafted: true\n"
			.. "Prefix: {range:0.5}IncreasedLife5\nItem Level: 77\nImplicits: 0\n"
			.. "{tags:resource,life}{prefix}{range:0.5}+(60-79) to maximum Life"
		local xml = with_item("Ring 1", ring_text)
		local file = build_file(xml)
		local result = support.run({ "show", file })
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		local output = support.decode(result.stdout)
		local ring = item_of(output, "Ring 1")
		assert.are.same({
			affix = "prefix",
			kind = "explicit",
			origin = "normal",
			range = "+(60-79) to maximum Life",
			text = "+70 to maximum Life",
			tier = 4,
			tiers = 8,
		}, ring.mods[1])
		assert.are.equal(1, #ring.mods)
		assert.are.equal(2, ring.freePrefixes)
		assert.are.equal(3, ring.freeSuffixes)
		assert.are.same(xml, support.read(file))
	end)

	it("leaves out free affixes when the affix of an explicit mod is not known", function()
		local ring_text = "Rarity: RARE\nDoom Loop\nSapphire Ring\nItem Level: 77\nImplicits: 0\n"
			.. "+65 to maximum Life"
		local output = show({ build_file(with_item("Ring 1", ring_text)) })
		local ring = item_of(output, "Ring 1")
		assert.are.same({ { kind = "explicit", text = "+65 to maximum Life" } }, ring.mods)
		assert.is_nil(ring.freePrefixes)
		assert.is_nil(ring.freeSuffixes)
	end)

	it("includes a jewel in its socket among the items", function()
		local jewel = "Rarity: RARE\nDoom Eye\nDiamond\nImplicits: 0\n+30 to maximum Life"
		local output = show({ build_file(with_jewel("32763", jewel)) })
		assert.are.equal(15, #output.items)
		local found = item_of(output, "Jewel 32763")
		assert.are.same("Doom Eye, Diamond", found.name)
		assert.are.same("Diamond", found.base)
		assert.are.same("RARE", found.rarity)
		assert.are.same({ { kind = "explicit", text = "+30 to maximum Life" } }, found.mods)
	end)

	it("prints the gem groups in PoB's order, with descriptions, supports and grants", function()
		local output = show({ support.fixture })
		assert.are.equal(9, #output.gemGroups)
		-- A skill that a support of the group triggers, and not one of its gems.
		assert.are.same({ name = "gui-build", mainSkill = "Dark Consequences" }, output.build)
		for index, group in ipairs(output.gemGroups) do
			assert.is_true(group.enabled, "group " .. index)
			if index == 4 then
				assert.is_true(group.mainSkill)
			else
				assert.is_nil(group.mainSkill)
			end
		end

		assert.are.same("Tree:8415", output.gemGroups[1].source)
		assert.is_nil(output.gemGroups[1].slot)
		assert.are.same("Weapon 1", output.gemGroups[2].slot)
		assert.are.same("Item:8:Golem Spell, Frigid Wand", output.gemGroups[2].source)
		assert.are.same("Weapon 2", output.gemGroups[3].slot)
		assert.are.same("Default Attack", output.gemGroups[3].source)
		assert.is_nil(output.gemGroups[4].slot)
		assert.is_nil(output.gemGroups[4].source)
		assert.are.same({
			"Life Remnants", "Harmonic Remnants II", "Abundant Remnants II", "Remnant Potency",
		}, tablex.imap(function(gem)
			return gem.name
		end, output.gemGroups[1].gems))
		assert.are.same({
			"Elemental Weakness", "Doedre's Undoing", "Imminent Doom", "Efficiency II", "Spell Cascade",
			"Lifetap",
		}, tablex.imap(function(gem)
			return gem.name
		end, output.gemGroups[4].gems))

		local weakness = select(1, gem_of(output, "Elemental Weakness"))
		assert.are.same({
			enabled = true,
			level = 18,
			quality = 0,
			name = "Elemental Weakness",
			support = false,
			description = "Curse all targets in an area after a short delay, lowering their Elemental Resistances.",
		}, weakness)
		assert.is_nil(weakness.grants)

		local shard = select(1, gem_of(output, "Shard of Winter"))
		assert.are.same({
			enabled = true,
			level = 18,
			quality = 0,
			name = "Shard of Winter",
			support = false,
			description = "Conjure a Frozen Shard that hovers above you and grows each time you recast this spell. "
				.. "After a short duration, the Shard launches at an enemy, dealing Cold damage in an area on impact "
				.. "and prioritising the last enemy targeted. The area of the impact grows the larger the Shard "
				.. "becomes. Consumes a Cold Infusion if possible to create Chilled Ground and Trigger Ice Fragments. "
				.. "The Frozen Shard does not collide with enemies.",
			grants = { {
				name = "Ice Fragments",
				description = "Projectiles which explode to deal Spell Cold Damage in an area after a short delay.",
			} },
		}, shard)

		local doedre = select(1, gem_of(output, "Doedre's Undoing"))
		assert.are.same({
			enabled = true,
			level = 1,
			quality = 0,
			name = "Doedre's Undoing",
			support = true,
			description = "Supports Curse Skills. Supported Skills create an area which Curses targets within it, "
				.. "and spawns Witchtoads in that area. Witchtoads leap at targets that get close, and seek out "
				.. "Cursed targets with higher aggression. Witchtoads violently explode when they land on a target, "
				.. "Triggering Dark Consequences.",
			grants = { {
				name = "Dark Consequences",
				description = "Explodes a Witchtoad to deal spell damage in an area.",
			} },
		}, doedre)

		local imminent = select(1, gem_of(output, "Imminent Doom"))
		assert.are.same({
			enabled = true,
			level = 1,
			quality = 0,
			name = "Imminent Doom",
			support = true,
			description = "Supports Curse Skills you cast yourself, causing them to trigger Doom Blast shortly "
				.. "after their Curses are removed from targets.",
			grants = { {
				name = "Doom Blast",
				description = "Deal Chaos damage in an area around the previously Cursed enemy.",
			} },
		}, imminent)

		local harmonic = select(1, gem_of(output, "Harmonic Remnants II"))
		assert.are.same("Supports Skills which create Remnants, allowing those Remnants to be collected from "
			.. "further away. ", harmonic.description)
		assert.is_true(harmonic.support)

		local drain = select(1, gem_of(output, "Essence Drain"))
		assert.are.equal(18, drain.level)
		assert.are.equal(20, drain.quality)
		assert.is_false(drain.support)
	end)

	it("leaves PoB's internal support effects out of what a gem grants", function()
		local xml = support.replace(support.fixture_xml,
			'gemId="Metadata/Items/Gem/SkillGemElementalWeakness" level="18" nameSpec="Elemental Weakness" quality="0" '
				.. 'skillId="ElementalWeaknessPlayer" variantId="ElementalWeakness"/>',
			'gemId="Metadata/Items/Gems/SkillGemBlasphemy" level="18" nameSpec="Blasphemy" quality="0" '
				.. 'skillId="BlasphemyPlayer" variantId="Blasphemy"/>')
		local blasphemy = select(1, gem_of(show({ build_file(xml) }), "Blasphemy"))
		assert.is_false(blasphemy.support)
		assert.is_truthy(blasphemy.description)
		assert.is_nil(blasphemy.grants)
	end)

	it("keeps disabled groups and gems, and prints an unknown gem without error", function()
		local disabled = support.replace(support.fixture_xml,
			'<Skill enabled="true" includeInFullDPS="nil" label="" mainActiveSkill="2" '
				.. 'mainActiveSkillCalcs="2" set1="true" set2="true" set3="true">',
			'<Skill enabled="false" includeInFullDPS="nil" label="" mainActiveSkill="2" '
				.. 'mainActiveSkillCalcs="2" set1="true" set2="true" set3="true">')
		disabled = support.replace(disabled,
			'<Gem corruptLevel="0" corrupted="nil" count="1" enableGlobal1="true" enableGlobal2="true" '
				.. 'enabled="true" gemId="Metadata/Items/Gem/SkillGemElementalWeakness"',
			'<Gem corruptLevel="0" corrupted="nil" count="1" enableGlobal1="true" enableGlobal2="true" '
				.. 'enabled="false" gemId="Metadata/Items/Gem/SkillGemElementalWeakness"')
		local unknown = support.replace(support.fixture_xml,
			'<Gem corruptLevel="0" corrupted="nil" count="1" enableGlobal1="true" enableGlobal2="true" '
				.. 'enabled="true" gemId="Metadata/Items/Gem/SkillGemElementalWeakness" level="18" '
				.. 'nameSpec="Elemental Weakness" quality="0" skillId="ElementalWeaknessPlayer" '
				.. 'variantId="ElementalWeakness"/>',
			'<Gem corruptLevel="0" corrupted="nil" count="1" enableGlobal1="true" enableGlobal2="true" '
				.. 'enabled="true" gemId="Metadata/Items/Gem/SkillGemMadeUp" level="18" '
				.. 'nameSpec="Made Up Gem" quality="7" skillId="MadeUpPlayer" variantId="MadeUp"/>')

		local runs = support.run_all({
			{ { "show", build_file(disabled) } },
			{ { "show", build_file(unknown) } },
		})
		for _, result in ipairs(runs) do
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
		end
		local disabled_out = support.decode(runs[1].stdout)
		local group = disabled_out.gemGroups[4]
		assert.are.equal(6, #group.gems)
		assert.is_false(group.enabled)
		assert.is_true(group.mainSkill)
		local weakness = group.gems[1]
		assert.are.same("Elemental Weakness", weakness.name)
		assert.is_false(weakness.enabled)

		local unknown_out = support.decode(runs[2].stdout)
		local unknown_group = unknown_out.gemGroups[4]
		assert.are.equal(6, #unknown_group.gems)
		assert.are.same({
			enabled = true,
			level = 18,
			quality = 7,
			name = "Made Up Gem",
		}, unknown_group.gems[1])
	end)

	it("prints the options that differ from PoB's default, in its order", function()
		local output = show({ build_file(with_config('<Input name="enemyIsBoss" string="Boss"/>'
			.. '<Input name="overridePowerCharges" number="2"/><Input name="usePowerCharges" boolean="true"/>'
			.. '<Input name="conditionLowLife" boolean="true"/><Input name="inDemonForm" boolean="false"/>'
			.. '<Input name="conditionEnemyCursed" boolean="false"/><Input name="multiplierWitheredStackCountSelf" number="10"/>'
			.. '<Input name="optionOfAnotherVersion" number="3"/>')) })
		assert.are.same({
			{ name = "conditionLowLife", label = "Are you always on Low Life?", value = true },
			{ name = "inDemonForm", label = "Are you in Demon Form?", value = false },
			{ name = "usePowerCharges", label = "Do you use Power Charges?", value = true },
			{ name = "overridePowerCharges", label = "# of Power Charges (if not maximum):", value = 2 },
			{ name = "enemyIsBoss", label = "Is the enemy a Boss?", value = "Boss" },
			{ name = "optionOfAnotherVersion", value = 3 },
		}, output.config)
	end)

	it("prints the options of the active set only, and none without options", function()
		local other = support.replace(support.fixture_xml, "</ConfigSet>", '</ConfigSet>'
			.. '<ConfigSet id="2" title="Other"><Input name="usePowerCharges" boolean="true"/></ConfigSet>')
		assert.are.same({}, show({ build_file(other) }).config)
		local active = support.replace(other, 'activeConfigSet="1"', 'activeConfigSet="2"')
		assert.are.same({ { name = "usePowerCharges", label = "Do you use Power Charges?", value = true } },
			show({ build_file(active) }).config)
	end)

	it("prints the custom modifiers, and marks a disabled group", function()
		local one = show({ build_file(support.with_custom_mod("+10 to maximum Life")) })
		assert.are.same({ { name = "customMods", value = "+10 to maximum Life" } }, one.config)
		local groups = show({ build_file(with_config(
			'<CustomModifierBlock title="Default" enabled="true"></CustomModifierBlock>'
			.. '<CustomModifierBlock title="Map" enabled="false">-10% to Fire Resistance</CustomModifierBlock>')) })
		assert.are.same({ { name = "customMods", label = "Map", value = "-10% to Fire Resistance", enabled = false } },
			groups.config)
	end)

	it("prints the allocated notables and keystones, without the small passives", function()
		local output = show({ support.fixture })
		assert.are.equal(34, #output.passives)
		for index, passive in ipairs(output.passives) do
			assert.is_true(passive.type == "notable" or passive.type == "keystone", passive.name)
			assert.is_true(index == 1 or output.passives[index - 1].name < passive.name, passive.name)
		end
		assert.are.same({ name = "Raw Mana", type = "notable",
			stats = { "8% increased maximum Mana", "10% increased Mana Cost of Skills" } },
			passive_of(output, "Raw Mana"))
		assert.are.same({ name = "Mind Over Matter", type = "keystone",
			stats = { "All Damage is taken from Mana before Life", "50% less Mana Recovery Rate" } },
			passive_of(output, "Mind Over Matter"))
		assert.are.same({ name = "Sunder the Flesh", type = "notable", ascendancy = "Blood Mage",
			stats = { "Base Critical Hit Chance for Spells is 15%" } },
			passive_of(output, "Sunder the Flesh"))
	end)

	it("tells the item that grants a passive, and the weapon set of one that counts in it only", function()
		local output = show({ support.fixture })
		assert.are.same({ name = "Chakra of Sight", type = "notable", source = "Item:11:Fireflower, Solar Amulet",
			stats = { "30% increased Light Radius", "Cannot be Blinded" } }, passive_of(output, "Chakra of Sight"))
		assert.are.equal(1, passive_of(output, "Overzealous").weaponSet)
		assert.are.equal(2, passive_of(output, "Overexposure").weaponSet)
	end)

	it("prints the keystones that the lines of items give, with the weapon set of a weapon", function()
		local boots = { name = "Whispers of Doom", type = "keystone", source = "Item:2:Windscream, Feathered Sandals",
			stats = { "You can apply an additional Curse", "Double Activation Delay of Curses" } }
		assert.are.same(boots, passive_of(show({ support.fixture }), "Whispers of Doom"))

		local bow = "Rarity: RARE\nDoom Branch\nCrude Bow\nImplicits: 0\nAvatar of Fire\nEldritch Battery"
		for slot, set in pairs({ ["Weapon 1"] = 1, ["Weapon 1 Swap"] = 2 }) do
			local output = show({ build_file(with_item(slot, bow)) })
			local keystone = passive_of(output, "Avatar of Fire")
			assert.are.equal("Item:99:Doom Branch, Crude Bow", keystone.source)
			assert.are.equal(set, keystone.weaponSet)
			-- One that the tree has too counts always, whatever the weapon, and is there once.
			assert.are.equal(1, #passives_of(output, "Eldritch Battery"))
			assert.is_nil(passive_of(output, "Eldritch Battery").weaponSet)
			assert.is_nil(passive_of(output, "Eldritch Battery").source)
			assert.are.equal(35, #output.passives)
		end
	end)

	it("keeps apart a passive of the tree in one weapon set and the grant of a weapon of another", function()
		local wand = "Rarity: RARE\nDoom Branch\nWithered Wand\nImplicits: 0\nAllocates Overzealous"
		local other = passives_of(show({ build_file(with_item("Weapon 1 Swap", wand)) }), "Overzealous")
		assert.are.equal(2, #other)
		assert.are.equal(1, other[1].weaponSet)
		assert.is_nil(other[1].source)
		assert.are.equal(2, other[2].weaponSet)
		assert.are.equal("Item:99:Doom Branch, Withered Wand", other[2].source)

		local same = passives_of(show({ build_file(with_item("Weapon 1", wand)) }), "Overzealous")
		assert.are.equal(1, #same)
		assert.are.equal(1, same[1].weaponSet)
		assert.are.equal("Item:99:Doom Branch, Withered Wand", same[1].source)
	end)

	it("says no weapon set of a passive of one set that an item always grants", function()
		local amulet = "Rarity: RARE\nDoom Locket\nSolar Amulet\nImplicits: 0\nAllocates Overzealous"
		local found = passives_of(show({ build_file(with_item("Amulet", amulet)) }), "Overzealous")
		assert.are.equal(1, #found)
		assert.is_nil(found[1].weaponSet)
		assert.are.equal("Item:99:Doom Locket, Solar Amulet", found[1].source)
	end)

	it("prints once for each weapon set what two weapons of it grant", function()
		local wand = "Rarity: RARE\nDoom Branch\nWithered Wand\nImplicits: 0\nAvatar of Fire"
		local focus = "Rarity: RARE\nDoom Song\nTwig Focus\nImplicits: 0\nAvatar of Fire"
		local build = with_item("Weapon 1", wand)
		build = with_item("Weapon 1 Swap", wand, build, 97)
		build = with_item("Weapon 2 Swap", focus, build, 96)
		local found = passives_of(show({ build_file(build) }), "Avatar of Fire")
		assert.are.same({ 1, 2 }, tablex.imap(function(passive)
			return passive.weaponSet
		end, found))
		assert.are.equal("Item:97:Doom Branch, Withered Wand", found[2].source)
	end)

	it("leaves out what a jewel grants in a socket that the weapon of the other set does not have", function()
		local function build_with(sockets)
			local bow = "Rarity: RARE\nDoom Bow\nCrude Bow\n" .. sockets .. "Implicits: 0"
			local jewel = "Rarity: RARE\nDoom Eye\nEmerald\nImplicits: 0\nAvatar of Fire"
			local build = support.with_new_item(with_item("Weapon 1 Swap", bow), 97, jewel)
			return build_file(support.replace(build, '<Slot itemId="0" itemPbURL="" name="Weapon 1 Set 3"/>',
				'<Slot itemId="0" itemPbURL="" name="Weapon 1 Set 3"/>'
				.. '<Slot itemId="97" itemPbURL="" name="Weapon 1 Swap Jewel Socket 1"/>'))
		end
		local with_socket = show({ build_with("Sockets: J\n") })
		assert.are.equal(2, passive_of(with_socket, "Avatar of Fire").weaponSet)
		local without = show({ build_with("") })
		assert.is_nil(passive_of(without, "Avatar of Fire"))
		for _, item in ipairs(without.items) do
			assert.are_not.equal("Weapon 1 Swap Jewel Socket 1", item.slot)
		end
	end)

	it("says no weapon set of what a jewel of the tree grants that a disabled socket of a weapon keeps too", function()
		local jewel = "Rarity: RARE\nDoom Eye\nEmerald\nImplicits: 0\nAvatar of Fire"
		local build = support.replace(with_jewel("61419", jewel),
			'<Slot itemId="0" itemPbURL="" name="Weapon 1 Set 3"/>',
			'<Slot itemId="0" itemPbURL="" name="Weapon 1 Set 3"/>'
			.. '<Slot itemId="98" itemPbURL="" name="Weapon 1 Jewel Socket 1"/>')
		local found = passives_of(show({ build_file(build) }), "Avatar of Fire")
		assert.are.equal(1, #found)
		assert.are.equal("Item:98:Doom Eye, Emerald", found[1].source)
		assert.is_nil(found[1].weaponSet)
	end)

	it("prints what a jewel adds to a passive and the numbers that it raises", function()
		local jewel = time_lost("Notable Passive Skills in Radius also grant +5 to all Attributes\n"
			.. "Notable Passive Skills in Radius also grant 5% increased maximum Life\n"
			.. "20% increased Effect of Notable Passive Skills in Radius")
		local build = with_jewel("61419", jewel)
		local expected = { "12% more Maximum Lightning Damage", "+6 to All Attributes", "6% increased Maximum Life" }
		assert.are.same(expected, passive_of(show({ build_file(build) }), "Pure Power").stats)

		-- The jewel counts in the weapon set of the passive, also when it is not the active one.
		local in_set = support.replace(build, '<WeaponSet2 nodes="', '<WeaponSet2 nodes="28975,')
		local passive = passive_of(show({ build_file(in_set) }), "Pure Power")
		assert.are.equal(2, passive.weaponSet)
		assert.are.same(expected, passive.stats)

		-- One in a socket of another weapon set does not reach it, nor a passive that always counts.
		local own = { "10% more Maximum Lightning Damage" }
		local apart = support.replace(in_set, '<WeaponSet1 nodes="', '<WeaponSet1 nodes="61419,')
		assert.are.same(own, passive_of(show({ build_file(apart) }), "Pure Power").stats)
		local other = support.replace(build, '<WeaponSet2 nodes="', '<WeaponSet2 nodes="61419,')
		assert.are.same(own, passive_of(show({ build_file(other) }), "Pure Power").stats)
	end)

	it("raises each number of a jewel's line once, also when two are the same", function()
		local output = show({ build_file(with_jewel("61419", time_lost(
			"Notable Passive Skills in Radius also grant Adds 10 to 12 Fire Damage to Attacks\n"
			.. "Notable Passive Skills in Radius also grant Adds 10 to 10 Cold Damage to Attacks\n"
			.. "20% increased Effect of Notable Passive Skills in Radius"))) })
		assert.are.same({ "12% more Maximum Lightning Damage", "Adds 12 to 14 Fire Damage to Attacks",
			"Adds 12 to 12 Cold Damage to Attacks" }, passive_of(output, "Pure Power").stats)
	end)

	it("raises the numbers that PoB keeps in another form than the text", function()
		-- The nodes are those of the socket, the passive and the way to them.
		local function stats_of(socket, nodes, name)
			local jewel = support.replace(time_lost("20% increased Effect of Notable Passive Skills in Radius"),
				"Radius: Large", "Radius: Very Large")
			local build = support.replace(with_jewel(socket, jewel), 'nodes="1506,', 'nodes="' .. nodes .. ',1506,')
			-- The way starts from a passive of the first weapon set.
			build = support.replace(build, '<WeaponSet1 nodes="', '<WeaponSet1 nodes="' .. nodes .. ",")
			return passive_of(show({ build_file(build) }), name).stats
		end
		-- PoB keeps what is over 100%.
		assert.is_truthy(tablex.find(stats_of("57242", "57242,37509,57617,51743,42452,28002,49938,30494,11741,"
			.. "50062,64357,506,6416,51821,39710", "Barrier of Venarius"),
			"Defend with 124% of Armour while not on Low Energy Shield"))
		-- It is the armour that is raised, not the chance, though PoB has the average of the two as well.
		assert.is_truthy(tablex.find(stats_of("27860", "27860,28892,37290,55925,60068,47263,38707,49734,20115,"
			.. "51821,39710,30494,11741,21453,10286,38066,25300,10100", "Breakage"),
			"10% chance to Defend with 220% of Armour"))
	end)

	it("prints each line of a jewel whose effect The Adorned raises once, with all its numbers", function()
		local jewel = support.replace(time_lost(
			"Notable Passive Skills in Radius also grant Adds 10 to 20 Fire Damage to Attacks\n"
			.. "Notable Passive Skills in Radius also grant +5 to all Attributes\n"
			.. "Notable Passive Skills in Radius also grant Defend with 120% of Armour\n"
			.. "20% increased Effect of Notable Passive Skills in Radius\nCorrupted"),
			"Rarity: RARE\nDoom Eye\n", "Rarity: MAGIC\n")
		local adorned = "Rarity: UNIQUE\nThe Adorned\nDiamond\nImplicits: 0\n"
			.. "80% increased Effect of Jewel Socket Passive Skills\ncontaining Corrupted Magic Jewels"
		local build = support.with_new_item(with_jewel("61419", jewel), 97, adorned)
		build = support.replace(build, "</Sockets>", '<Socket nodeId="32763" itemId="97"/></Sockets>')
		local expected = { "12% more Maximum Lightning Damage", "Adds 21 to 43 Fire Damage to Attacks",
			"+10 to All Attributes", "Defend with 143% of Armour" }
		assert.are.same(expected, passive_of(show({ build_file(build) }), "Pure Power").stats)

		-- The same in a weapon set that is not the active one, where PoB raises only what The Adorned does.
		local in_set = support.replace(build, '<WeaponSet2 nodes="', '<WeaponSet2 nodes="28975,')
		assert.are.same(expected, passive_of(show({ build_file(in_set) }), "Pure Power").stats)
	end)

	it("prints the keystone that a timeless jewel puts in the place of another", function()
		local jewel = "Rarity: UNIQUE\nUndying Hate\nTimeless Jewel\nRadius: Very Large\nImplicits: 0\n"
			.. "Glorifying the defilement of 5000 souls in tribute to Amanamu\n"
			.. "Passives in radius are Conquered by the Abyssals\nHistoric"
		local build = support.replace(with_jewel("36130", jewel), 'nodes="1506,', 'nodes="36130,1506,')
		local output = show({ build_file(build) })
		assert.is_nil(passive_of(output, "Eldritch Battery"))
		assert.are.same({ name = "Sacrifice of Flesh", type = "keystone", stats = {
			"When taking damage from Hits, 20% of Life Loss is prevented, "
				.. "then 150% of Life Loss prevented this way is Lost over 4 seconds",
		} }, passive_of(output, "Sacrifice of Flesh"))
	end)

	it("prints the option chosen in a notable as one more, since the notable itself gives nothing", function()
		local build, count = support.fixture_xml:gsub('<Spec .->', '<Spec ascendClassId="1" classId="3" '
			.. 'masteryEffects="" nodes="45394,30726,27144,34566,49874" secondaryAscendClassId="nil" treeVersion="1_0">', 1)
		assert.are.equal(1, count)
		local output = show({ build_file(build) })
		assert.is_truthy(passive_of(output, "Traditions of Combat"))
		local option = passive_of(output, "Karui Artefacts")
		assert.are.equal("notable", option.type)
		assert.are.equal("Master at Arms", option.ascendancy)
		assert.are.equal("+200 to maximum Life", option.stats[1])
	end)

	it("prints no passives for a build without them", function()
		-- The boots and the amulet grant one each.
		local bare = support.fixture_xml:gsub('nodes="1506,[^"]*"', 'nodes=""')
			:gsub('itemId="11"', 'itemId="0"'):gsub('itemId="2"', 'itemId="0"')
		assert.are.same({}, show({ build_file(bare) }).passives)
	end)

	it("leaves the configuration and the passives out with --slot", function()
		local output = show({ support.fixture, "--slot", "Ring 1" })
		assert.is_nil(output.config)
		assert.is_nil(output.passives)
	end)

	it("prints one slot with --slot, whose text changes no stat in simulate", function()
		local output = show({ support.fixture, "--slot", "Ring 1" })
		assert.are.same({ name = "gui-build" }, output.build)
		assert.is_nil(output.gemGroups)
		assert.are.equal(1, #output.items)
		local ring = output.items[1]
		assert.are.same("Ring 1", ring.slot)
		assert.are.same("Sorrow Twirl, Sapphire Ring", ring.name)
		assert.is_truthy(ring.text)
		assert.is_truthy(ring.text:find("Sapphire Ring", 1, true))
		assert.is_truthy(ring.text:find("+(20-29) to maximum Life", 1, true))

		local request = support.request_file({ changes = { { slot = "Ring 1", item = ring.text } } })
		local simulated = support.run({ "simulate", support.fixture, "--request", request })
		assert.are.equal(0, simulated.code, simulated.stdout .. simulated.stderr)
		local simulated_out = support.decode(simulated.stdout)
		assert.are.same({}, simulated_out.changes)
		assert.is_nil(simulated_out.warnings)
		assert.are.same({ {
			item = "Sorrow Twirl, Sapphire Ring",
			replaced = "Sorrow Twirl, Sapphire Ring",
			slot = "Ring 1",
		} }, simulated_out.applied)
	end)

	it("shows the same level and quality of gems as simulate", function()
		local request = support.request_file({ changes = { { gem = "Elemental Weakness", level = 19, quality = 25 } } })
		local results = support.run_all({
			{ { "show", support.fixture } },
			{ { "simulate", support.fixture, "--request", request } },
		})
		for _, result in ipairs(results) do
			assert.are.equal(0, result.code, result.stdout .. result.stderr)
		end
		local shown = select(1, gem_of(support.decode(results[1].stdout), "Elemental Weakness"))
		local applied = support.decode(results[2].stdout).applied[1]
		assert.are.same("Elemental Weakness", applied.gem)
		assert.are.same(shown.level, applied.level.before)
		assert.are.same(shown.quality, applied.quality.before)
		assert.are.equal(19, applied.level.after)
		assert.are.equal(25, applied.quality.after)
	end)

	it("refuses an unknown or empty slot, listing the valid slots", function()
		local unknown = support.run({ "show", support.fixture, "--slot", "Nope" })
		local err = support.error_of(unknown)
		assert.are.equal("invalid_request", err.code)
		local slots = "slots: Weapon 1, Weapon 1 Swap, Weapon 2, Weapon 2 Swap, Helmet,"
		assert.is_truthy(err.message:find(slots, 1, true), err.message)
		assert.is_truthy(err.message:find("Jewel 32763, Jewel 61419", 1, true), err.message)

		local empty = support.run({ "show", support.fixture, "--slot", "Jewel 32763" })
		local empty_err = support.error_of(empty)
		assert.are.equal("invalid_request", empty_err.code)
		assert.is_truthy(empty_err.message:find("has no item", 1, true), empty_err.message)
	end)
end)
