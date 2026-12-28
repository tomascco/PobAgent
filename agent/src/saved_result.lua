-- Reads a listing back from a file with the output of `trade`. Anything may have written the
-- file, so nothing in it is taken for granted.
local file = require("pl.file")
local adjustment = require("adjustment")
local checks = require("checks")
local items = require("items")
local json = require("json")
local runes = require("runes")

local saved_result = {}

-- Where the address of every listing is.
local site = "https://www.pathofexile.com/trade2/"

local function failure(code, message)
	return nil, { code = code, message = message }
end

local function invalid(reason)
	return failure("invalid_result", "not the output of a search of `pob-agent trade`: " .. reason)
end

-- Whether the address is under that of the trade site, also after a browser reads it: one
-- takes "\" for "/", leaves out tabs and line ends, and resolves "..".
local function is_trade_address(address)
	if type(address) ~= "string" or address:sub(1, #site) ~= site or address:find("[%s%c\\]") then
		return false
	end
	local path = address:match("^[^?#]*"):gsub("%%2[eE]", ".")
	return not (path .. "/"):find("/../", 1, true)
end

-- The list of listings in the text of the file, or nil and the error.
local function read_listings(text)
	local result, json_err = json.decode(text)
	if json_err then
		return invalid("it is not valid JSON: " .. json_err)
	elseif not json.is_object(result) then
		return invalid("it is not a JSON object")
	elseif result.error then
		local message = json.is_object(result.error) and result.error.message
		return invalid("it is an error" .. (type(message) == "string" and ": " .. message or ""))
	elseif not json.is_array(result.listings) then
		return invalid("it has no 'listings'" .. (result.query and "; run the search without --query-only" or ""))
	end
	return result.listings
end

-- What `trade` says that it changed in an item before judging it.
local names = checks.list_of(checks.text)
local adjusted_fields = checks.object_of({
	anoint = names,
	quality = checks.object_of({ before = checks.number, after = checks.whole(0) }, { "after" }),
	runes = checks.object_of({ before = names, after = names }, { "after" }),
	sockets = checks.object_of({ before = checks.number, after = checks.number }, {}),
}, {})

-- The listing at that position of the result in the file, counted from 1: its `name`,
-- `price`, `seller` and `url`, the text of its `item` and what was `adjusted` in it, which only
-- saved_result.to_equip() checks. Or nil and the error.
function saved_result.listing(source, position)
	local text, read_err = file.read(source)
	if not text then
		return failure("result_unreadable", "cannot read the result: " .. tostring(read_err))
	end
	local listings, listings_err = read_listings(text)
	if not listings then
		return nil, listings_err
	end
	local listing = listings[position]
	if listing == nil then
		return failure("listing_not_found", "no listing at that position: the result has " .. #listings
			.. (#listings == 1 and " listing" or " listings"))
	elseif not json.is_object(listing) then
		return invalid("the listing is not a JSON object")
	end
	local name = type(listing.item) == "string" and listing.item:match("^Rarity: [^\n]*\n([^\n]+)")
	if not name or type(listing.seller) ~= "string" or not json.is_object(listing.price) then
		return invalid("the listing has no item name, seller or price")
	elseif not is_trade_address(listing.url) then
		return invalid("the 'url' of the listing is missing or not under " .. site)
	end
	return {
		name = name, price = listing.price, seller = listing.seller, url = listing.url,
		item = listing.item, adjusted = listing.adjusted,
	}
end

-- An error for a listing whose item cannot be used, as nil and the error.
saved_result.invalid = invalid

-- The same listing, for its item to be equipped: `adjusted` is what `trade` prints, or absent.
function saved_result.to_equip(source, position)
	local listing, listing_err = saved_result.listing(source, position)
	if not listing then
		return nil, listing_err
	end
	local message = listing.adjusted ~= nil and adjusted_fields(listing.adjusted, "adjusted")
	if message then
		return invalid(message)
	end
	return listing
end

-- The item of the listing as `trade` judged it, with its `adjusted` changes made, and the item
-- as it was for sale before they were made. Or nil and the error. `place` is the name of the
-- field in the request, such as "listing" or "changes[0].listing".
function saved_result.listed_item(items_tab, listing, place)
	local listed = items.read(listing.item)
	if not listed then
		return invalid("PoB cannot read the item of '" .. place .. "'")
	end
	local item = items.reread(listed)
	local adjusted = listing.adjusted or {}
	local message = adjusted.anoint and adjustment.set_anoints(item, adjusted.anoint)
	if not message and adjusted.runes then
		local _, runes_message = runes.set(items_tab, item, adjusted.runes.after, place .. ".adjusted.runes.after")
		message = runes_message
	end
	if message then
		return invalid("the item of '" .. place .. "' cannot have what was adjusted: " .. message)
	end
	item.quality = adjusted.quality and adjusted.quality.after or item.quality
	return items.reread(item), listed
end

return saved_result
