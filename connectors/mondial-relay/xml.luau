-- Bounded XML response reader shared by the French carrier bundles.
-- Based on the CalDAV connector parser; no DTD or external entity expansion.
export type Element = {ns: string, name: string, attributes: {[string]: string}, children: {Element}, text: string}
local NONE: {Element} = table.freeze({})
local ENTITIES: {[string]: string} = {lt = "<", gt = ">", amp = "&", quot = "\"", apos = "'"}

local function unescapeXml(value: string): string
	return (string.gsub(value, "&(#?)(%w+);", (function(numeric: string, name: string): string
		if numeric == "" then
			local entity = ENTITIES[name]
			if entity == nil then error("unknown XML entity &" .. string.sub(name, 1, 40) .. ";") end
			return entity
		end
		local code = if string.sub(name, 1, 1) == "x" then tonumber(string.sub(name, 2), 16) else tonumber(name, 10)
		if code == nil or code < 1 or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then error("invalid XML character reference") end
		return utf8.char(code)
	end :: any)))
end

local function parseXml(source: string): Element
	assert(#source <= 8 * 1024 * 1024, "XML response exceeds 8 MiB")
	local nodes = 0
	local root: Element = {ns = "", name = "", attributes = {}, children = {}, text = ""}
	local stack: {Element} = {root}
	local qnames: {string} = {""}
	local scopes: {{[string]: string}} = {{xml = "http://www.w3.org/XML/1998/namespace"}}
	local texts: {{string}} = {{}}
	local position = 1
	while true do
		local open = string.find(source, "<", position, true)
		local chunk = string.sub(source, position, (open or #source + 1) - 1)
		if #stack == 1 then assert(not string.find(chunk, "%S"), "text outside XML root") end
		if chunk ~= "" then table.insert(texts[#texts], unescapeXml(chunk)) end
		if open == nil then break end
		local head = string.sub(source, open, open + 8)
		if string.sub(head, 1, 4) == "<!--" then
			local close = string.find(source, "-->", open + 4, true)
			if close == nil then error("unterminated XML comment") end
			position = close + 3
		elseif head == "<![CDATA[" then
			local close = string.find(source, "]]>", open + 9, true)
			if close == nil then error("unterminated CDATA section") end
			table.insert(texts[#texts], string.sub(source, open + 9, close - 1))
			position = close + 3
		elseif string.sub(head, 1, 2) == "<?" then
			local close = string.find(source, "?>", open + 2, true)
			if close == nil then error("unterminated XML declaration") end
			position = close + 2
		elseif string.sub(head, 1, 2) == "<!" then
			error("XML declarations such as DOCTYPE are refused")
		elseif string.sub(head, 1, 2) == "</" then
			local qname, after = string.match(source, "^([^%s>]+)%s*>()", open + 2)
			if qname == nil or #stack == 1 or qname ~= qnames[#qnames] then error("mismatched XML closing tag") end
			local element = table.remove(stack) :: Element
			element.text = table.concat(table.remove(texts) :: {string})
			table.remove(qnames)
			table.remove(scopes)
			position = after :: number
		else
			local qname, at = string.match(source, "^([%w_:%.%-]+)()", open + 1)
			if qname == nil then error("invalid XML tag") end
			local scope = scopes[#scopes]
			local declared = false
			local empty = false
			local attributes: {[string]: string} = {}
			local attributeNames: {[string]: boolean} = {}
			local cursor = at :: number
			while true do
				local p = string.match(source, "^%s*()", cursor) :: number
				if string.sub(source, p, p + 1) == "/>" then empty = true; cursor = p + 2; break end
				if string.sub(source, p, p) == ">" then cursor = p + 1; break end
				local name, quote, from = string.match(source, "^([%w_:%.%-]+)%s*=%s*(['\"])()", p)
				if name == nil then error("invalid XML attribute") end
				assert(not attributeNames[name], "duplicate XML attribute")
				attributeNames[name] = true
				local close = string.find(source, quote :: string, from :: number, true)
				if close == nil then error("unterminated XML attribute") end
				local value = unescapeXml(string.sub(source, from :: number, close - 1))
				cursor = close + 1
				if name == "xmlns" or string.sub(name :: string, 1, 6) == "xmlns:" then
					if not declared then
						scope = table.clone(scope)
						declared = true
					end
					scope[if name == "xmlns" then "" else string.sub(name :: string, 7)] = value
				elseif not string.find(name :: string, ":", 1, true) then
					attributes[name :: string] = value
				end
			end
			local prefix, localName = string.match(qname :: string, "^([^:]*):(.+)$")
			if prefix == nil then prefix, localName = "", qname end
			local ns = scope[prefix :: string]
			if ns == nil then
				if prefix ~= "" then error("undeclared XML namespace prefix " .. (prefix :: string)) end
				ns = ""
			end
			local element: Element = {ns = ns, name = localName :: string, attributes = attributes, children = {}, text = ""}
			nodes += 1
			assert(nodes <= 50000 and #stack <= 64, "XML response complexity exceeds limit")
			table.insert(stack[#stack].children, element)
			if not empty then
				table.insert(stack, element)
				table.insert(qnames, qname :: string)
				table.insert(scopes, scope)
				table.insert(texts, {})
			end
			position = cursor
		end
	end
	if #stack ~= 1 then error("unclosed XML element") end
	assert(#root.children == 1, "XML response must have one root")
	return root
end

local function children(element: Element?, ns: string, name: string): {Element}
	local found: {Element} = {}
	for _, item in (if element then element.children else NONE) :: {Element} do
		if item.ns == ns and item.name == name then table.insert(found, item) end
	end
	return found
end

local function child(element: Element?, ns: string, name: string): Element?
	return children(element, ns, name)[1]
end

local function escapeXml(value: string): string
	return (string.gsub(value, "[<>&\"']", {["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ["\""] = "&quot;", ["'"] = "&apos;"}))
end

return {parse = parseXml, child = child, children = children, escape = escapeXml}
