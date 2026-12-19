-- Checks that a file is well-formed XML with a PathOfBuilding2 root. PoB loads
-- any text as an empty level 1 character, so this has to happen before it.
local check = {}

local function valid_entities(text)
	local index = 1
	while true do
		local amp = text:find("&", index, true)
		if not amp then
			return true
		end
		local rest = text:sub(amp)
		local valid = rest:match("^&#%d+;") or rest:match("^&#[xX]%x+;") or rest:match("^&[%a_][%w%._:%-]*;")
		if not valid then
			return false
		end
		index = amp + #valid
	end
end

local function parse_tag(text, position)
	local index = position + 1
	local closing = false
	if text:sub(index, index) == "/" then
		closing = true
		index = index + 1
	end
	local name = text:match("^([%a_:][%w_:%.%-]*)", index)
	if not name then
		return nil, "invalid tag name"
	end
	index = index + #name
	local self_closing = false
	while true do
		local whitespace = text:match("^%s*", index)
		index = index + #whitespace
		local char = text:sub(index, index)
		if char == "" then
			return nil, "unterminated tag"
		elseif char == ">" then
			index = index + 1
			break
		elseif char == "/" then
			if text:sub(index, index + 1) ~= "/>" then
				return nil, "invalid tag ending"
			end
			self_closing = true
			index = index + 2
			break
		elseif closing then
			return nil, "attributes in a closing tag"
		elseif whitespace == "" then
			return nil, "expected whitespace before an attribute"
		end
		local attribute = text:match("^([%a_:][%w_:%.%-]*)", index)
		if not attribute then
			return nil, "invalid attribute name"
		end
		index = index + #attribute
		index = index + #text:match("^%s*", index)
		if text:sub(index, index) ~= "=" then
			return nil, "expected '=' after an attribute name"
		end
		index = index + 1
		index = index + #text:match("^%s*", index)
		local quote = text:sub(index, index)
		if quote ~= '"' and quote ~= "'" then
			return nil, "expected a quoted attribute value"
		end
		local close = text:find(quote, index + 1, true)
		if not close then
			return nil, "unterminated attribute value"
		end
		local value = text:sub(index + 1, close - 1)
		if value:find("<", 1, true) then
			return nil, "'<' in an attribute value"
		end
		if not valid_entities(value) then
			return nil, "invalid entity in an attribute value"
		end
		index = close + 1
	end
	if closing and self_closing then
		return nil, "invalid closing tag"
	end
	return { name = name, closing = closing, self_closing = self_closing, next = index }
end

function check.validate(text)
	if type(text) ~= "string" or text == "" then
		return false, "empty file"
	end
	text = text:gsub("^\239\187\191", "")
	local position = 1
	local length = #text
	local stack = {}
	local roots = 0
	local root_name
	while position <= length do
		local open = text:find("<", position, true)
		local chunk = text:sub(position, open and open - 1 or length)
		if chunk ~= "" then
			if #stack == 0 and chunk:find("%S") then
				return false, "content outside the root element"
			end
			if not valid_entities(chunk) then
				return false, "invalid entity"
			end
		end
		if not open then
			break
		end
		local rest = text:sub(open)
		if rest:sub(1, 4) == "<!--" then
			local close = text:find("-->", open + 4, true)
			if not close then
				return false, "unterminated comment"
			end
			position = close + 3
		elseif rest:sub(1, 9) == "<![CDATA[" then
			local close = text:find("]]>", open + 9, true)
			if not close then
				return false, "unterminated CDATA section"
			end
			position = close + 3
		elseif rest:sub(1, 2) == "<?" then
			local close = text:find("?>", open + 2, true)
			if not close then
				return false, "unterminated processing instruction"
			end
			position = close + 2
		elseif rest:sub(1, 2) == "<!" then
			local close = text:find(">", open + 2, true)
			if not close then
				return false, "unterminated declaration"
			end
			position = close + 1
		else
			local tag, err = parse_tag(text, open)
			if not tag then
				return false, err
			end
			if tag.closing then
				if #stack == 0 then
					return false, "unexpected closing tag"
				end
				if stack[#stack] ~= tag.name then
					return false, "mismatched tag '" .. tag.name .. "'"
				end
				stack[#stack] = nil
			else
				if #stack == 0 then
					roots = roots + 1
					root_name = tag.name
				end
				if not tag.self_closing then
					stack[#stack + 1] = tag.name
				end
			end
			position = tag.next
		end
	end
	if #stack > 0 then
		return false, "unclosed element '" .. stack[#stack] .. "'"
	end
	if roots ~= 1 then
		return false, "expected one root element"
	end
	if root_name ~= "PathOfBuilding2" then
		return false, "root element is '" .. tostring(root_name) .. "', not 'PathOfBuilding2'"
	end
	return true
end

return check
