local dir = require("pl.dir")
local path = require("pl.path")
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local recorded_box, search_all, output_of = trade_site.recorded_box, trade_site.search_all, trade_site.output_of
local handmade_box, by_seller = trade_site.handmade_box, trade_site.by_seller
local near, assert_near, build_file = support.near, support.assert_near, support.build_file
local with_item = support.with_item

after_each(support.clean_up)

-- The text of an item with that quality in place of its own, if it has one.
local function with_quality(item, quality)
	return support.replace(item:gsub("Quality: %d+\n", ""), "Implicits:", "Quality: " .. quality .. "\nImplicits:")
end

-- The text of an item without anoints, with those of the passive skills.
local function with_anoints(item, passives)
	local count = tonumber(item:match("Implicits: (%d+)"))
	local lines = { "Implicits: " .. count + #passives }
	for _, passive in ipairs(passives) do
		lines[#lines + 1] = "{enchant}Allocates " .. passive
	end
	return support.replace(item, "Implicits: " .. count, table.concat(lines, "\n"))
end

-- The text of an amulet for with_item(), with the lines as its enchantments. It is corrupted
-- like the one in the fixture: that does not stop its anoint from being copied. `header` and
-- `mod` replace the rarity, name and base, and the only mod.
local function amulet_text(enchantments, header, mod)
	local lines = { header or "Rarity: Rare\nDoom Loop\nAmber Amulet", "Implicits: " .. #enchantments }
	for _, line in ipairs(enchantments) do
		lines[#lines + 1] = "{enchant}" .. line
	end
	return table.concat(tablex.insertvalues(lines, { mod or "+50 to maximum Life", "Corrupted" }), "\n")
end

-- The properties of a listing with that quality. That of a catalyst has another name.
local function quality_property(quality, name)
	return { { name = name or "[Quality]", values = { { "+" .. quality .. "%", 1 } } } }
end

-- A listing of an amulet with the lines as its enchantments.
local function amulet_listing(id, enchantments, fields)
	return trade_site.listing(id, tablex.merge({ typeLine = "Amber Amulet", implicitMods = {},
		enchantMods = tablex.imap(function(line)
			return { description = line }
		end, enchantments) }, fields or {}, true))
end

-- A build with a jewel in the socket.
local jewelled = support.with_jewel("61419",
	"Rarity: Rare\nDoom Eye\nSapphire\nImplicits: 0\n20% increased maximum Life")

-- What `stats` prints for each of the builds.
local function stats_of(builds)
	return tablex.imap(function(result)
		assert.are.equal(0, result.code, result.stdout .. result.stderr)
		return support.decode(result.stdout)
	end, support.run_all(tablex.imap(function(text)
		return { { "stats", build_file(text) } }
	end, builds)))
end

-- The changes of a listing by stat, for the player or for the minion.
local function changes_by_stat(listing, kind)
	local found = {}
	for _, change in ipairs(listing.changes) do
		if change.kind == (kind or "player") then
			assert.is_nil(found[change.stat], "listed twice: " .. change.stat)
			found[change.stat] = change
		end
	end
	return found
end

-- Fails unless the changes are the differences between two maps of stats, and only those.
local function assert_changes(before, after, changes)
	for stat in pairs(tablex.merge(before, after, true)) do
		if before[stat] == after[stat] then
			assert.is_nil(changes[stat], stat .. " did not change")
		else
			assert.is_truthy(changes[stat], stat .. " is missing")
			assert_near(before[stat], changes[stat].before, stat)
			assert_near(after[stat], changes[stat].after, stat)
		end
	end
	for stat in pairs(changes) do
		assert.is_truthy(before[stat] or after[stat], "`stats` does not print " .. stat)
	end
end

describe("a listing", function()
	it("has every stat that `stats` prints differently with the item equipped", function()
		local results = search_all({ { recorded_box("ring") }, { recorded_box("weapon"), fields = '"slot": "Weapon 1"' } })
		local ring, weapon = output_of(results[1]).listings, output_of(results[2]).listings
		local printed = stats_of({
			support.fixture_xml,
			with_item("Ring 1", ring[1].item), with_item("Ring 1", ring[10].item), with_item("Weapon 1", weapon[1].item),
		})
		for index, listing in ipairs({ ring[1], ring[10], weapon[1] }) do
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(listing))
		end
	end)

	it("has the small differences of large stats too", function()
		local build = support.with_custom_mod("+40000000 to maximum Life")
		local box = handmade_box({ trade_site.listing("ring") })
		local output = output_of(search_all({ { box, build = build_file(build) } })[1])
		local listing = output.listings[1]
		local printed = stats_of({ build, with_item("Ring 1", listing.item, build) })
		local before, after = printed[1].stats.Life, printed[2].stats.Life
		assert.is_true(before ~= after and near(before, after))
		assert.are.same({ kind = "player", stat = "Life", before = before, after = after }, changes_by_stat(listing).Life)
	end)

	it("counts the minion, the skills in Full DPS and the increases that PoB sums for the sidebar", function()
		local life = trade_site.listing("life", { explicitMods = {
			{ description = "10% increased maximum Life" }, { description = "30% increased Chaos Damage" },
			{ description = "Minions have 20% increased maximum Life" },
		} })
		local minion, full_dps = support.with_minion(), support.with_full_dps()
		local results = search_all({
			{ handmade_box({ life }), build = build_file(minion) },
			{ handmade_box({ life }), build = build_file(full_dps) },
		})
		local with_minion, with_full_dps = output_of(results[1]).listings[1], output_of(results[2]).listings[1]
		local printed = stats_of({ minion, with_item("Ring 1", with_minion.item, minion),
			full_dps, with_item("Ring 1", with_full_dps.item, full_dps) })

		assert_changes(printed[1].stats, printed[2].stats, changes_by_stat(with_minion))
		assert_changes(printed[1].minionStats, printed[2].minionStats, changes_by_stat(with_minion, "minion"))
		assert.is_truthy(changes_by_stat(with_minion, "minion").Life)
		assert.is_truthy(changes_by_stat(with_minion)["Spec:LifeInc"])

		assert_changes(printed[3].stats, printed[4].stats, changes_by_stat(with_full_dps))
		local skill = changes_by_stat(with_full_dps, "fullDps")["Essence Drain"]
		assert_near(printed[3].fullDpsSkills[1].dps, skill.before)
		assert_near(printed[4].fullDpsSkills[1].dps, skill.after)
	end)

	it("has as gain the average of what each weighted stat gains, and the best come first", function()
		local results = search_all({
			{ recorded_box("ring") },
			{ recorded_box("ring"), fields = '"statWeights": [{"stat": "TotalEHP", "weightMult": 3}]' },
		})
		local both, only_ehp = output_of(results[1]).listings, output_of(results[2]).listings
		local printed = stats_of({ support.fixture_xml, with_item("Ring 1", both[1].item),
			with_item("Ring 1", both[10].item), with_item("Ring 1", only_ehp[1].item) })
		local function gain(after, stat)
			return (after.stats[stat] / printed[1].stats[stat] - 1) * 100
		end
		-- By default, the damage weighs 1 and the Total EHP 0.5. No skill is in Full DPS.
		for index, listing in ipairs({ both[1], both[10] }) do
			local after = printed[index + 1]
			assert_near((gain(after, "TotalDPS") + 0.5 * gain(after, "TotalEHP")) / 1.5, listing.gainPercent)
		end
		assert_near(gain(printed[4], "TotalEHP"), only_ehp[1].gainPercent)
		for _, listings in ipairs({ both, only_ehp }) do
			assert.are.equal(10, #listings)
			for index = 2, #listings do
				assert.is_true(listings[index - 1].gainPercent >= listings[index].gainPercent)
			end
		end
		assert.is_true(only_ehp[10].gainPercent < 0)
	end)

	it("comes last, in the site's order, when PoB gives no number for its gain", function()
		local function with_life(id, amount)
			return trade_site.listing(id, { explicitMods = { { description = "+" .. amount .. " to maximum Life" } } })
		end
		local exe = support.patched_pob("Classes/TradeQuery.lua", function(text)
			return support.replace(text, "local percentChange = (statRatio - 1) * 100",
				"local percentChange = newOutput.Life > 2600 and 0 / 0 or (statRatio - 1) * 100")
		end)
		local box = handmade_box({
			with_life("none 1", 200), with_life("worse", 10), with_life("none 2", 300), with_life("better", 60),
			with_life("none 3", 200),
		})
		local listings = output_of(search_all({ { box } }, exe)[1]).listings
		assert.are.same({ "better", "worse", "none 1", "none 2", "none 3" }, tablex.imap(function(listing)
			return (listing.seller:gsub("^Seller of ", ""))
		end, listings))
	end)

	it("gains nothing with Runic Ward unless the request includes it", function()
		local function with_ward(id, fields, amount)
			local mods = { { description = "+50 to maximum Life" } }
			if amount then
				mods[2] = { description = "+" .. amount .. " to maximum [RunicWard|Runic Ward]" }
			end
			return trade_site.listing(id, tablex.merge({ explicitMods = mods }, fields, true))
		end
		local helmet = { typeLine = "Iron Crown", implicitMods = {} }
		local rings = { with_ward("ward", {}, 35), with_ward("plain", {}) }
		local helmets = { with_ward("ward", helmet, 35), with_ward("plain", helmet) }
		-- A build that has Runic Ward already, on the item that the listing replaces.
		local warded = build_file(with_item("Ring 1", table.concat({
			"Rarity: Rare", "Doom Loop", "Sapphire Ring", "Implicits: 1", "+25% to Cold Resistance",
			"+50 to maximum Life", "+35 to maximum Runic Ward",
		}, "\n")))
		local results = search_all({
			{ handmade_box(rings) },
			{ handmade_box(helmets), fields = '"slot": "Helmet"' },
			{ handmade_box(rings), build = warded },
			{ handmade_box(rings), fields = '"includeRunicWard": true' },
		})
		for index, result in ipairs(results) do
			local listings = by_seller(output_of(result))
			local ward, plain = listings.ward, listings.plain
			if index < 4 then
				assert_near(plain.gainPercent, ward.gainPercent)
			else
				assert.is_true(ward.gainPercent > plain.gainPercent + 10)
			end
			-- The stats are as PoB computes them in every case.
			if index ~= 3 then
				-- The helmet is judged with 20% quality, which raises its Runic Ward too.
				local after = index == 2 and 42 or 35
				assert.are.same({ kind = "player", stat = "Ward", before = 0, after = after }, changes_by_stat(ward).Ward)
				assert.is_true(changes_by_stat(ward).TotalEHP.after > 2 * changes_by_stat(plain).TotalEHP.after)
			end
		end
		-- The Runic Ward of the replaced item does not count as a loss either.
		local replaced = by_seller(output_of(results[3]))
		assert.are.same({}, replaced.ward.changes)
		assert.are.equal(35, changes_by_stat(replaced.plain).Ward.before)
		assert_near(0, replaced.plain.gainPercent)
	end)

	it("says which requirements the build stops meeting, but not those it did not meet before", function()
		-- The ring in the slot gives 32 Intelligence, of the 186 in the build, which needs 137.
		-- The amulet gives 12 Spirit, of which 1 is free.
		local plain = trade_site.listing("plain")
		local clever = trade_site.listing("clever", { explicitMods = { { description = "+40 to Intelligence" } } })
		local amulet = trade_site.listing("amulet", { typeLine = "Amber Amulet", implicitMods = {} })
		-- These ask for more than the 77 Strength and the 87 Dexterity in the build.
		local maul = trade_site.listing("maul", { typeLine = "Giant Maul", implicitMods = {} })
		local bow = trade_site.listing("bow", { typeLine = "Gemini Bow", implicitMods = {} })
		local results = search_all({
			{ handmade_box({ plain, clever }), build = build_file(support.with_custom_mod("-20 to Intelligence")) },
			{ handmade_box({ plain }), build = build_file(support.with_custom_mod("-60 to Intelligence")) },
			{ handmade_box({ amulet }), fields = '"slot": "Amulet"' },
			{ handmade_box({ amulet }), fields = '"slot": "Amulet"',
				build = build_file(support.with_custom_mod("-5 to Spirit")) },
			{ handmade_box({ maul, bow }), fields = '"slot": "Weapon 1"' },
		})
		local short = by_seller(output_of(results[1]))
		assert.are.same({ "Intelligence" }, short.plain.unmet)
		assert.is_nil(short.clever.unmet)
		assert.is_nil(output_of(results[2]).listings[1].unmet)
		assert.are.same({ "Spirit" }, output_of(results[3]).listings[1].unmet)
		assert.is_nil(output_of(results[4]).listings[1].unmet)
		local weapons = by_seller(output_of(results[5]))
		assert.are.same({ "Strength" }, weapons.maul.unmet)
		assert.are.same({ "Dexterity" }, weapons.bow.unmet)
	end)

	it("is dropped and counted when PoB cannot parse it or it does not fit the slot", function()
		local box = handmade_box({
			trade_site.listing("unknown", { typeLine = "Strange Hoop" }),
			trade_site.listing("amulet", { typeLine = "Amber Amulet" }),
			trade_site.listing("ring"),
			trade_site.listing("helmet", { typeLine = "Iron Crown" }),
		})
		local output = output_of(search_all({ { box } })[1])
		assert.are.same({ found = 50, fetched = 4, complete = true,
			dropped = { unparsed = 1, wrongSlot = 2 } }, output.counts)
		assert.are.equal(1, #output.listings)
		assert.are.equal("Seller of ring", output.listings[1].seller)
	end)

	it("is judged with 20% quality when its base takes it, it has less and it can still be changed", function()
		local function quality_listing(id, quality, fields)
			return trade_site.listing(id, tablex.merge({ typeLine = "Iron Crown", implicitMods = {},
				properties = quality and quality_property(quality) }, fields or {}, true))
		end
		-- The item in the slot has other runes, which are not copied.
		local runes = { sockets = { { group = 0, type = "rune" } },
			runeMods = { { description = "+18% to [Resistances|Lightning Resistance]" } } }
		local output = output_of(search_all({
			{ handmade_box({
				quality_listing("none"), quality_listing("some", 12, runes),
				quality_listing("full", 20), quality_listing("more", 25),
				quality_listing("corrupted", 12, { corrupted = true }), quality_listing("mirrored", 12, { mirrored = true }),
				quality_listing("sanctified", 12, { sanctified = true }),
				quality_listing("corrupted none", nil, { corrupted = true }),
			}), fields = '"slot": "Helmet"' },
		})[1])
		local helmets = by_seller(output)
		assert.are.same({ quality = { before = 0, after = 20 } }, helmets.none.adjusted)
		assert.are.same({ quality = { before = 12, after = 20 } }, helmets.some.adjusted)
		-- What is printed is the item on sale.
		assert.is_nil(helmets.none.item:find("Quality", 1, true))
		assert.is_truthy(helmets.some.item:find("Quality: 12\n", 1, true))

		local judged_with = { none = 20, some = 20, full = 20, more = 25, corrupted = 12, mirrored = 12, sanctified = 12,
			["corrupted none"] = 0 }
		local names = tablex.keys(judged_with)
		local printed = stats_of(tablex.insertvalues({ support.fixture_xml }, tablex.imap(function(name)
			return with_item("Helmet", with_quality(helmets[name].item, judged_with[name]))
		end, names)))
		for index, name in ipairs(names) do
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(helmets[name]))
			if name ~= "none" and name ~= "some" then
				assert.is_nil(helmets[name].adjusted, name)
			end
		end
	end)

	it("of a weapon is judged with the damage it has with 20% quality", function()
		local function equipped(quality)
			local item = "Rarity: Rare\nDoom Loop\nWooden Club\nImplicits: 0\n+50 to maximum Life"
			return with_item("Weapon 1", with_quality(item, quality), support.with_mace_skill())
		end
		local build = equipped(0)
		local mace = trade_site.listing("mace", { typeLine = "Wooden Club", implicitMods = {},
			properties = quality_property(5) })
		local listing = output_of(search_all({
			{ handmade_box({ mace }), fields = '"slot": "Weapon 1"', build = build_file(build) },
		})[1]).listings[1]
		assert.are.same({ quality = { before = 5, after = 20 } }, listing.adjusted)
		local printed = stats_of({ build, equipped(20), equipped(5) })
		assert_changes(printed[1].stats, printed[2].stats, changes_by_stat(listing))
		-- The quality does change the damage.
		assert.is_true(printed[2].stats.TotalDPS > printed[3].stats.TotalDPS)
	end)

	-- PoB leaves the catalyst out of the item: the site's text has the mods as it made them.
	it("of a ring or an amulet with a catalyst is judged by its text, with no quality added", function()
		local properties = quality_property(5, "Quality (Cold Modifiers)")
		local cold = { { description = "+30% to [Resistances|Cold Resistance]" } }
		local results = search_all({
			{ handmade_box({ trade_site.listing("ring", { properties = properties, explicitMods = cold }) }) },
			-- It has the anoint of the amulet in the slot, so that has nothing to change either.
			{ handmade_box({ amulet_listing("amulet", { "Allocates Chakra of Sight" },
				{ properties = properties, explicitMods = cold }) }), fields = '"slot": "Amulet"' },
		})
		local ring, amulet = output_of(results[1]).listings[1], output_of(results[2]).listings[1]
		local printed = stats_of({ support.fixture_xml, with_item("Ring 1", ring.item), with_item("Amulet", amulet.item) })
		for index, listing in ipairs({ ring, amulet }) do
			assert.is_nil(listing.adjusted)
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(listing))
			assert.is_truthy(changes_by_stat(listing).ColdResistOverCap)
		end
	end)

	-- In these, Beef is the anoint that gives Strength and Pure Energy the one that does not.
	it("is judged with the anoint of the item in the slot when it can still be changed", function()
		local build = with_item("Amulet", amulet_text({ "+13% to Chaos Resistance", "Allocates Pure Energy" }))
		local own = { "Allocates Beef" }
		local box = handmade_box({
			amulet_listing("none", {}), amulet_listing("own", own),
			amulet_listing("same", { "Allocates Pure Energy" }),
			amulet_listing("corrupted", own, { corrupted = true }), amulet_listing("mirrored", own, { mirrored = true }),
			amulet_listing("sanctified", own, { sanctified = true }), amulet_listing("corrupted none", {}, { corrupted = true }),
		})
		local output = output_of(search_all({ { box, fields = '"slot": "Amulet"', build = build_file(build) } })[1])
		local listings = by_seller(output)
		local anoints = { none = "Pure Energy", own = "Pure Energy", same = "Pure Energy", corrupted = "Beef",
			mirrored = "Beef", sanctified = "Beef", ["corrupted none"] = false }
		local names = tablex.keys(anoints)
		local printed = stats_of(tablex.insertvalues({ build }, tablex.imap(function(name)
			return with_item("Amulet", amulet_text(anoints[name] and { "Allocates " .. anoints[name] } or {}))
		end, names)))
		for index, name in ipairs(names) do
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(listings[name]))
			local copied = name == "none" or name == "own"
			assert.are.same(copied and { anoint = { "Pure Energy" } } or nil, listings[name].adjusted, name)
		end
		-- The anoints do change the stats, and what is printed is the item on sale.
		assert.is_true(listings.none.gainPercent > listings["corrupted none"].gainPercent)
		assert.is_truthy(changes_by_stat(listings.corrupted).Str)
		assert.is_nil(changes_by_stat(listings.own).Str)
		assert.is_nil(listings.none.item:find("Allocates", 1, true))
		assert.is_truthy(listings.own.item:find("Allocates Beef", 1, true))
	end)

	it("that is not an amulet gets the anoint only if it can have one, and the quality as well", function()
		local build = with_item("Helmet", with_anoints(
			"Rarity: Rare\nDoom Loop\nIron Crown\nImplicits: 0\n+50 to maximum Life\nRaven-Touched", { "Beef" }))
		local function helmet(id, mods)
			return trade_site.listing(id, { typeLine = "Iron Crown", implicitMods = {}, explicitMods = mods,
				properties = quality_property(5) })
		end
		local life = { description = "+50 to maximum Life" }
		local box = handmade_box({ helmet("raven", { life, { description = "Raven-Touched" } }), helmet("plain", { life }) })
		local output = output_of(search_all({ { box, fields = '"slot": "Helmet"', build = build_file(build) } })[1])
		local listings = by_seller(output)
		local quality = { before = 5, after = 20 }
		assert.are.same({ anoint = { "Beef" }, quality = quality }, listings.raven.adjusted)
		assert.are.same({ quality = quality }, listings.plain.adjusted)

		local printed = stats_of({ build,
			with_item("Helmet", with_quality(with_anoints(listings.raven.item, { "Beef" }), 20)),
			with_item("Helmet", with_quality(listings.plain.item, 20)) })
		assert_changes(printed[1].stats, printed[2].stats, changes_by_stat(listings.raven))
		assert_changes(printed[1].stats, printed[3].stats, changes_by_stat(listings.plain))
		-- Only the one without the anoint loses its Strength, and both have more Armour.
		assert.is_nil(changes_by_stat(listings.raven).Str)
		assert.is_truthy(changes_by_stat(listings.plain).Str)
		assert.is_truthy(changes_by_stat(listings.raven).Armour)
	end)

	it("keeps its own anoint when the item in the slot has none, or there is no item", function()
		local cases = {
			with_item("Amulet", amulet_text({})),
			with_item("Amulet", amulet_text({ "+13% to Chaos Resistance" })),
			support.replace(support.fixture_xml, 'itemId="11" itemPbURL="" name="Amulet"',
				'itemId="0" itemPbURL="" name="Amulet"'),
		}
		local results = search_all(tablex.imap(function(build)
			return { handmade_box({ amulet_listing("own", { "Allocates Beef" }) }), fields = '"slot": "Amulet"',
				build = build_file(build) }
		end, cases))
		for _, result in ipairs(results) do
			local listing = output_of(result).listings[1]
			assert.is_nil(listing.adjusted)
			assert.is_truthy(changes_by_stat(listing).Str)
		end
	end)

	it("gets no more anoints than it can have", function()
		local build = with_item("Amulet", amulet_text({ "Allocates Pure Energy", "Allocates Beef" },
			"Rarity: Unique\nStrugglescream\nStellar Amulet", "Can have 3 additional Instilled Modifiers"))
		local strugglescream = { rarity = "Unique", name = "Strugglescream", typeLine = "Stellar Amulet",
			explicitMods = { { description = "Can have 3 additional Instilled Modifiers" } } }
		local box = handmade_box({ amulet_listing("one", {}), amulet_listing("many", {}, strugglescream),
			amulet_listing("reordered", { "Allocates Beef", "Allocates Pure Energy" }, strugglescream) })
		local output = output_of(search_all({ { box, fields = '"slot": "Amulet"', build = build_file(build) } })[1])
		local listings = by_seller(output)
		assert.are.same({ anoint = { "Pure Energy" } }, listings.one.adjusted)
		assert.are.same({ anoint = { "Pure Energy", "Beef" } }, listings.many.adjusted)
		-- It has the same anoints already, in another order.
		assert.is_nil(listings.reordered.adjusted)

		local printed = stats_of({ build,
			with_item("Amulet", with_anoints(listings.one.item, { "Pure Energy" })),
			with_item("Amulet", with_anoints(listings.many.item, { "Pure Energy", "Beef" })),
			with_item("Amulet", listings.reordered.item) })
		for index, name in ipairs({ "one", "many", "reordered" }) do
			assert_changes(printed[1].stats, printed[index + 1].stats, changes_by_stat(listings[name]))
		end
		-- Only the one with room for a single anoint loses the Strength of the second.
		assert.is_truthy(changes_by_stat(listings.one).Str)
		assert.is_nil(changes_by_stat(listings.many).Str)
	end)

	it("of a jewel is judged in the chosen socket, in place of the jewel there", function()
		local function jewel(id, base, mods, radius)
			return trade_site.listing(id, { name = "Doom Eye", typeLine = base, implicitMods = {},
				properties = radius and { { name = "Radius", values = { { radius, 0 } } } },
				explicitMods = tablex.imap(function(line)
					return { description = line }
				end, mods) })
		end
		local base = { jewel("base", "Emerald", { "15% increased Spell Damage", "5% increased maximum Life" }),
			trade_site.listing("ring") }
		local radius = { jewel("radius", "Time-Lost Diamond",
			{ "Notable Passive Skills in Radius also grant 2% increased maximum Life",
				"Small Passive Skills in Radius also grant 3% increased Spell Damage" }, "Large") }
		local results = search_all({
			{ handmade_box(base), fields = '"slot": "Jewel 61419", "jewelType": "Base"' },
			{ handmade_box(base), fields = '"slot": "Jewel 61419", "jewelType": "Base"', build = build_file(jewelled) },
			{ handmade_box(radius), fields = '"slot": "Jewel 61419", "jewelType": "Radius"' },
			{ handmade_box(radius), fields = '"slot": "Jewel 32763", "jewelType": "Radius"' },
		})
		local outputs = tablex.imap(output_of, results)
		assert.are.equal(1, outputs[1].counts.dropped.wrongSlot)
		local in_empty, in_filled = outputs[1].listings[1], outputs[2].listings[1]
		local first, second = outputs[3].listings[1], outputs[4].listings[1]
		local printed = stats_of({ support.fixture_xml, jewelled, support.with_jewel("61419", in_empty.item),
			support.with_jewel("61419", first.item), support.with_jewel("32763", second.item) })
		assert_changes(printed[1].stats, printed[3].stats, changes_by_stat(in_empty))
		assert_changes(printed[2].stats, printed[3].stats, changes_by_stat(in_filled))
		assert_changes(printed[1].stats, printed[4].stats, changes_by_stat(first))
		assert_changes(printed[1].stats, printed[5].stats, changes_by_stat(second))
		local life = changes_by_stat(in_filled).Life
		assert.is_true(in_empty.gainPercent > 0 and life.after < life.before)
		-- Each socket has other passives in its radius.
		assert.are_not.equal(changes_by_stat(first).TotalDPS.after, changes_by_stat(second).TotalDPS.after)
	end)

	-- Affliction Enforcer is one of the passives that this class has in a version of its own.
	it("of a Megalomaniac is judged by the passives it allocates", function()
		local function megalomaniac(id, kind, passives)
			return trade_site.listing(id, { rarity = "Unique", name = "Megalomaniac", typeLine = "Diamond",
				implicitMods = {}, explicitMods = {}, corrupted = true,
				[kind] = tablex.imap(function(passive)
					return { description = "Allocates [" .. passive .. "]" }
				end, passives) })
		end
		local listings = {
			megalomaniac("damage", "enchantMods", { "Burnout", "Affliction Enforcer" }),
			megalomaniac("life", "explicitMods", { "Unbending" }),
		}
		local fields = '"slot": "Jewel 61419", "special": {"itemName": "Megalomaniac"}'
		local results = search_all({
			{ handmade_box(listings), fields = fields },
			{ handmade_box(listings), fields = fields, build = build_file(jewelled) },
		})
		local in_empty, in_filled = by_seller(output_of(results[1])), by_seller(output_of(results[2]))
		local printed = stats_of({ support.fixture_xml, jewelled, support.with_jewel("61419", in_empty.damage.item),
			support.with_jewel("61419", in_empty.life.item) })
		for index, name in ipairs({ "damage", "life" }) do
			assert_changes(printed[1].stats, printed[index + 2].stats, changes_by_stat(in_empty[name]))
			assert_changes(printed[2].stats, printed[index + 2].stats, changes_by_stat(in_filled[name]))
			assert.is_nil(in_empty[name].adjusted)
		end
		assert.is_true(in_empty.damage.gainPercent > in_empty.life.gainPercent)
		assert.is_true(in_empty.life.gainPercent > 0)
		assert.is_true(in_filled.life.gainPercent < 0)
	end)

	it("counts for the jewels that count the equipped items by the tags of their mods", function()
		-- The bonus of Greater Vitae Affinity for the fifth item with a life mod is 6% increased
		-- maximum Life. The fixture has six of them, in its two rings and four other slots.
		local jewel_text = "Rarity: Unique\nPale Sovereign's Demand\nDiamond\nImplicits: 0\n"
			.. "Grants Greater Vitae Affinity\nCorrupted"
		local five = support.replace(support.with_jewel("61419", jewel_text), '<Slot itemId="18"', '<Slot itemId="0"')
		local four = support.replace(five, '<Slot itemId="4"', '<Slot itemId="0"')
		local function ring(id, affix)
			return trade_site.listing(id, { explicitMods = {
				trade_site.rolled_mod("+136 to maximum Life", 3299347043, affix, 54),
			} })
		end
		local boxes = tablex.imap(function(build)
			return { handmade_box({ ring("tagged", "Virile"), ring("untagged", "of Nothing") }), build = build_file(build) }
		end, { five, four })
		local results = search_all(boxes)
		local kept, raised = by_seller(output_of(results[1])), by_seller(output_of(results[2]))
		local printed = stats_of({ five, with_item("Ring 1", kept.tagged.item, five), four })

		assert_changes(printed[1].stats, printed[2].stats, changes_by_stat(kept.tagged))
		assert_changes(printed[3].stats, printed[2].stats, changes_by_stat(raised.tagged))
		local increased = printed[1].stats["Spec:LifeInc"]
		assert.is_nil(changes_by_stat(kept.tagged)["Spec:LifeInc"])
		assert.are.equal(increased - 6, changes_by_stat(kept.untagged)["Spec:LifeInc"].after)
		assert.are.equal(increased, changes_by_stat(raised.tagged)["Spec:LifeInc"].after)
		assert.is_nil(changes_by_stat(raised.untagged)["Spec:LifeInc"])
		assert.is_true(kept.tagged.gainPercent > kept.untagged.gainPercent)
		assert.is_true(raised.tagged.gainPercent > raised.untagged.gainPercent)
	end)

	it("leaves the build file as it was", function()
		local build = build_file(support.fixture_xml)
		output_of(search_all({ { recorded_box("ring"), build = build } })[1])
		assert.are.equal(support.fixture_xml, support.read(build))
		assert.are.same({ build }, dir.getfiles(path.dirname(build)))
	end)
end)
