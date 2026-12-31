local dkjson = require("dkjson")
local file = require("pl.file")
local socket = require("socket")
local tablex = require("pl.tablex")
local support = require("support")
local trade_site = require("trade_site")
local decode = support.decode

after_each(support.clean_up)

local site = "https://www.pathofexile.com/trade2/"

-- A folder with a fake `xdg-open` first on the PATH: it writes the number of its arguments
-- and each of them to the file `opened`, and then runs the shell command.
local function desktop(command)
	local folder = support.temp_dir(support.on_cleanup)
	support.mkdir(folder .. "/bin")
	support.write(folder .. "/bin/xdg-open", table.concat({
		"#!/bin/sh",
		"printf '%s\\n' $# \"$@\" >" .. support.quote(folder .. "/opened"),
		command or "exit 0",
	}, "\n") .. "\n")
	support.shell("chmod", "+x", folder .. "/bin/xdg-open")
	return folder
end

local function listing(name, fields)
	return tablex.merge({
		item = "Rarity: Rare\n" .. name .. "\nSapphire Ring\nItem Level: 80",
		price = { amount = 1.5, currency = "divine" },
		seller = "Seller of " .. name,
		url = site .. "search/poe2/Rise%20of%20Tests/" .. name:gsub(" ", "_"),
		gainPercent = 3,
	}, fields or {}, true)
end

-- Runs `open` on a file with the result, given as text or as a table.
local function open(folder, result, position, options)
	support.write(folder .. "/result.json", type(result) == "table" and dkjson.encode(result) or result)
	options = tablex.merge({ env = { PATH = folder .. "/bin:" .. os.getenv("PATH") } }, options or {}, true)
	return support.run({ "open", folder .. "/result.json", tostring(position) }, options)
end

-- What the fake `xdg-open` received, or nil when it did not run.
local function opened(folder)
	return (file.read(folder .. "/opened"))
end

local three = { listings = { listing("Doom Loop"), listing("Rune Grip"), listing("Gale Coil") } }

describe("pob-agent open", function()
	it("opens the address of the listing and says which one it is", function()
		-- A shell would change this address if it read it.
		local url = site .. "search/poe2/It's%20$HOME/a_b-c==?x=1&y=`id`;*"
		local result = { listings = { listing("Doom Loop"), listing("Rune Grip", { url = url }) } }
		local folder = desktop()
		local run = open(folder, result, 2)
		assert.are.equal(0, run.code, run.stdout .. run.stderr)
		assert.are.same({ opened = {
			position = 2,
			name = "Rune Grip",
			price = { amount = 1.5, currency = "divine" },
			seller = "Seller of Rune Grip",
		} }, decode(run.stdout))
		assert.are.equal("1\n" .. url .. "\n", opened(folder))
	end)

	it("lets a browser that stays open run and answers within about 5 seconds", function()
		local folder = desktop("echo $$ >\"${0%/bin/*}/pid\"; echo noise; echo noise >&2; exec sleep 30")
		local started = socket.gettime()
		local run = open(folder, three, 1)
		local took = socket.gettime() - started
		local pid = support.read(folder .. "/pid"):match("%d+")
		support.on_cleanup(function()
			os.execute("kill " .. pid .. " 2>/dev/null")
		end)
		assert.are.equal(0, run.code, run.stdout .. run.stderr)
		assert.are.equal("Doom Loop", decode(run.stdout).opened.name)
		assert.is_true(took > 4 and took < 8, "it took " .. took .. " s")
		assert.are.equal("sleep\n", support.read("/proc/" .. pid .. "/comm"))
	end)

	it("keeps what xdg-open prints out of the output and does not wait after its end", function()
		local folder = desktop("echo noise; echo noise >&2")
		local started = socket.gettime()
		local run = open(folder, three, 3)
		assert.is_true(socket.gettime() - started < 3)
		assert.are.equal(0, run.code, run.stdout .. run.stderr)
		assert.are.equal(3, decode(run.stdout).opened.position)
	end)

	it("opens a listing of what trade prints", function()
		local box = trade_site.handmade_box({ trade_site.listing("a"), trade_site.listing("b", { name = "Rune Grip" }) })
		local search = trade_site.search_all({ { box } })[1]
		local folder = desktop()
		for position, listed in ipairs(trade_site.output_of(search).listings) do
			local run = open(folder, search.stdout, position)
			assert.are.equal(0, run.code, run.stdout .. run.stderr)
			assert.are.same({
				position = position,
				name = listed.item:match("Doom Loop") or "Rune Grip",
				price = listed.price,
				seller = listed.seller,
			}, decode(run.stdout).opened)
			assert.are.equal("1\n" .. listed.url .. "\n", opened(folder))
		end
	end)

	it("works without the submodule and without a session", function()
		local folder = desktop()
		local run = open(folder, three, 1, { exe = support.fake_root(folder), env = { HOME = folder .. "/nowhere",
			PATH = folder .. "/bin:" .. os.getenv("PATH") } })
		assert.are.equal(0, run.code, run.stdout .. run.stderr)
	end)

	it("refuses wrong arguments and lists the command", function()
		local usage = "; usage: pob-agent open <result> <position>; see `pob-agent open --help`"
		local cases = {
			{ {}, "missing result" },
			{ { "r.json" }, "missing position" },
			{ { "r.json", "" }, "missing position" },
			{ { "r.json", "1", "2" }, "unexpected argument '2'" },
			{ { "-", "1" }, "unknown option '-'" },
			{ { "r.json", "-1" }, "unknown option '-1'" },
		}
		for _, position in ipairs({ "0", "00", "1.5", "abc", "1e1", "0x1", " 1", "1\n" }) do
			cases[#cases + 1] = { { "r.json", position }, "the position must be a whole number from 1 on, not '"
				.. position .. "'" }
		end
		for _, case in ipairs(cases) do
			local run = support.run({ "open", unpack(case[1]) })
			assert.are.equal(2, run.code, run.stdout .. run.stderr)
			assert.are.same({ code = "usage", message = case[2] .. usage }, decode(run.stdout).error)
		end
		local message = decode(support.run({}).stdout).error.message
		assert.is_truthy(message:find("pob-agent open <result> <position>", 1, true), message)
	end)

	it("reports a file it cannot read", function()
		local folder = support.temp_dir(support.on_cleanup)
		for _, source in ipairs({ folder .. "/none.json", folder }) do
			local err = support.error_of(support.run({ "open", source, "1" }))
			assert.are.equal("result_unreadable", err.code)
			assert.is_truthy(err.message:find(source, 1, true), err.message)
		end
	end)

	it("refuses what is not the output of a search", function()
		local folder = desktop()
		local failed = '{"error": {"code": "rate_limited", "message": "try again later"}}'
		local cases = {
			failed,
			"", "Waiting 3 s", "[]", "3", "null", '{"listings": 3}', '{"listings": {}}', '{"listings": [3]}',
			'{"build": {"name": "curses"}, "slot": "Ring 1", "query": {}, "mods": [], "statWeights": []}',
			{ listings = { listing("Doom Loop", { item = "" }) } },
			{ listings = { listing("Doom Loop", { seller = 3 }) } },
			{ listings = { listing("Doom Loop", { price = 3 }) } },
		}
		for _, case in ipairs(cases) do
			local shown = type(case) == "table" and dkjson.encode(case) or case
			assert.are.equal("invalid_result", support.error_of(open(folder, case, 1)).code, shown)
		end
		local err = support.error_of(open(folder, failed, 1))
		assert.is_truthy(err.message:find("try again later", 1, true), err.message)
		assert.is_nil(opened(folder))
	end)

	it("opens nothing but the trade site", function()
		local folder = desktop()
		local addresses = {
			dkjson.null, 3, "", "file:///etc/passwd", "/etc/passwd", "--help",
			"http://www.pathofexile.com/trade2/search", "https://www.pathofexile.com/trade2",
			"https://www.pathofexile.com/trade/search", "https://www.pathofexile.com.example.org/trade2/",
			"https://www.pathofexile.com@example.org/trade2/", "https://example.org/" .. site,
			site .. "../logout", site .. "search/%2E%2e/../logout", site .. "..", site .. "..?a", site .. "..\\logout",
			site .. ".\t./logout", site .. "a b", site .. "a\nb", " " .. site,
		}
		for _, address in ipairs(addresses) do
			local result = { listings = { listing("Doom Loop", { url = address }) } }
			local err = support.error_of(open(folder, result, 1))
			assert.are.equal("invalid_result", err.code, tostring(address))
		end
		local without = listing("Doom Loop")
		without.url = nil
		assert.are.equal("invalid_result", support.error_of(open(folder, { listings = { without } }, 1)).code)
		assert.is_nil(opened(folder))
	end)

	it("says how many listings there are when the position is after the last one", function()
		local folder = desktop()
		for _, case in ipairs({
			{ three, "4", "the result has 3 listings" },
			{ three, "99999999999999999999", "the result has 3 listings" },
			{ { listings = { listing("Doom Loop") } }, "2", "the result has 1 listing" },
			{ '{"listings": []}', "1", "the result has 0 listings" },
		}) do
			local err = support.error_of(open(folder, case[1], case[2]))
			assert.are.same({ code = "listing_not_found", message = "no listing at that position: " .. case[3] }, err)
		end
		assert.is_nil(opened(folder))
	end)

	it("says why the browser did not open", function()
		for _, case in ipairs({
			{ "exit 3", "xdg-open ended with exit code 3: it did not find a browser" },
			{ "sleep 1; exit 9", "xdg-open ended with exit code 9" },
		}) do
			local err = support.error_of(open(desktop(case[1]), three, 1))
			assert.are.same({ code = "open_failed", message = "cannot open the browser: " .. case[2] }, err)
		end

		-- Every program that the command needs but xdg-open.
		local folder = support.temp_dir(support.on_cleanup)
		support.mkdir(folder .. "/bin")
		for _, name in ipairs({ "bash", "sh", "luajit", "readlink", "dirname", "timeout", "setsid", "head" }) do
			support.shell("sh", "-c", 'ln -s "$(command -v "$1")" "$2"', "sh", name, folder .. "/bin/" .. name)
		end
		local err = support.error_of(open(folder, three, 1, { env = { PATH = folder .. "/bin" } }))
		assert.are.same({ code = "open_failed", message = "cannot open the browser: xdg-open is not installed" }, err)
	end)
end)
