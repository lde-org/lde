--- Changes JSON the way a person would: all that is not changed stays as it was written, with its spaces and
--- comments. The text has to be valid, so decode it first.
const json = require("lde-core.base.json")

const jsonText = {}

---@class lde.jsonText.Member
---@field name string
---@field from integer # Where the name starts.
---@field valueFrom integer
---@field valueTo integer # The last character of the value.

--- The next character which is neither a space nor in a comment.
---@param text string
---@param at integer
---@return integer
local function skipSpace(text, at)
	while true do
		at = text:find("%S", at) or #text + 1
		const start = text:sub(at, at + 1)
		if start == "//" then
			at = text:find("\n", at, true) or #text + 1
		elseif start == "/*" then
			const _, last = text:find("*/", at + 2, true)
			at = (last or #text) + 1
		else
			return at
		end
	end
end

--- The last character of the string which starts here.
---@param text string
---@param at integer
---@return integer
local function endOfString(text, at)
	const stop = "[\\" .. text:sub(at, at) .. "]"
	local found = text:find(stop, at + 1)
	while found and text:sub(found, found) == "\\" do found = text:find(stop, found + 2) end
	return found or #text
end

--- The last character of the value which starts here, or of the name of a field.
---@param text string
---@param at integer
---@return integer
local function endOfValue(text, at)
	const first = text:sub(at, at)
	if first == '"' or first == "'" then return endOfString(text, at) end
	if first ~= "{" and first ~= "[" then return (text:find("[%s,:%]}/]", at + 1) or #text + 1) - 1 end

	at = skipSpace(text, at + 1)
	while at <= #text and not text:find("^[%]}]", at) do
		const last = text:find("^[,:]", at) and at or endOfValue(text, at)
		at = skipSpace(text, last + 1)
	end
	return at
end

---@param text string
---@param open integer # Where the object starts.
---@return lde.jsonText.Member[]
---@return integer close
local function readMembers(text, open)
	const members = {} ---@type lde.jsonText.Member[]
	local at = skipSpace(text, open + 1)
	while at <= #text and text:sub(at, at) ~= "}" do
		const nameTo = endOfValue(text, at)
		const name = text:sub(at, nameTo)
		const valueFrom = skipSpace(text, skipSpace(text, nameTo + 1) + 1)
		const valueTo = endOfValue(text, valueFrom)
		members[#members + 1] = {
			name = name:match("^[\"'](.*)[\"']$") or name, from = at, valueFrom = valueFrom, valueTo = valueTo,
		}
		at = skipSpace(text, valueTo + 1)
		if text:sub(at, at) == "," then at = skipSpace(text, at + 1) end
	end
	return members, at
end

---@param members lde.jsonText.Member[]
---@param name string
---@return integer?
local function indexOf(members, name)
	for index, member in ipairs(members) do
		if member.name == name then return index end
	end
	return nil
end

--- The spaces before this place, if there is nothing else in its line.
---@param text string
---@param at integer
---@return string?
local function indentAt(text, at)
	return text:sub(1, at - 1):match("\n([ \t]*)$")
end

---@param value unknown
---@param indent string? # Of the line it starts in. All goes into one line without it.
---@param unit string # One level of indentation.
---@return string
local function render(value, indent, unit)
	-- A line break in a string is written as \n, so each real one is only there for the looks.
	const encoded = json.encode(value):gsub("\n$", "")
	if indent then
		return (encoded:gsub("\n(\t*)", tabs -> "\n" .. indent .. unit:rep(#tabs)))
	end
	return (encoded:gsub("%[\n%s*", "["):gsub("\n%s*%]", "]"):gsub("\n%s*", " "))
end

--- Whether an object is written in one line.
---@param text string
---@param member lde.jsonText.Member
local function isOneLine(text, member)
	const value = text:sub(member.valueFrom, member.valueTo)
	return value:find("^{.*%S.*}$") ~= nil and not value:find("\n", 1, true)
end

--- Adds a field after the others.
---@param text string
---@param open integer
---@param name string
---@param value unknown
---@param unit string
---@return string
local function append(text, open, name, value, unit)
	const members, close = readMembers(text, open)
	const key = json.encode(name):gsub("\n$", "") .. ": "
	const last = members[#members]
	if not last then
		const outer = text:sub(1, open):match("([ \t]*)[^\n]*$") or ""
		const inside = text:sub(open + 1, close - 1):gsub("%s+$", "")
		return text:sub(1, open) .. inside .. "\n" .. outer .. unit .. key .. render(value, outer .. unit, unit)
			.. "\n" .. outer .. text:sub(close)
	end

	const indent = indentAt(text, last.from)
	if not indent then
		return text:sub(1, last.valueTo) .. ", " .. key .. render(value, nil, unit) .. text:sub(last.valueTo + 1)
	end

	const comma = skipSpace(text, last.valueTo + 1)
	const hasComma = text:sub(comma, comma) == ","
	const from = hasComma and comma or last.valueTo
	-- A comment behind the last entry stays there.
	local lineEnd = (text:find("\n", from, true) or #text + 1) - 1
	if lineEnd >= close then lineEnd = from end
	return text:sub(1, from) .. (hasComma and "" or ",") .. text:sub(from + 1, lineEnd)
		.. "\n" .. indent .. key .. render(value, not isOneLine(text, last) and indent or nil, unit)
		.. (hasComma and "," or "") .. text:sub(lineEnd + 1)
end

---@param text string
---@param open integer
---@param path string[]
---@param depth integer
---@param value unknown
---@param unit string
---@return string
local function setIn(text, open, path, depth, value, unit)
	const members = readMembers(text, open)
	const name = assert(path[depth])
	const index = indexOf(members, name)
	const member = index and members[index]
	if member and depth < #path and text:sub(member.valueFrom, member.valueFrom) == "{" then
		return setIn(text, member.valueFrom, path, depth + 1, value, unit)
	end

	for level = #path, depth + 1, -1 do value = { [assert(path[level])] = value } end
	if not member then return append(text, open, name, value, unit) end
	const indent = not isOneLine(text, member) and indentAt(text, member.from) or nil
	return text:sub(1, member.valueFrom - 1) .. render(value, indent, unit) .. text:sub(member.valueTo + 1)
end

--- Sets one field, at its place if it is there already.
---@param text string
---@param path string[] # { "dependencies", "json" }. Objects on the way are made if there are none.
---@param value unknown
---@return string
function jsonText.set(text, path, value)
	const open = skipSpace(text, 1)
	const first = readMembers(text, open)[1]
	const unit = first and indentAt(text, first.from) or "\t"
	const changed = setIn(text, open, path, 1, value, unit ~= "" and unit or "\t")
	return text:find("\r\n", 1, true) and (changed:gsub("\r?\n", "\r\n")) or changed
end

--- Where a comment ends which stands in the same line after this place. Otherwise the place itself.
---@param text string
---@param at integer
---@return integer
local function afterComment(text, at)
	return text:match("^[ \t]*//[^\r\n]*()", at) or at
end

---@param text string
---@param members lde.jsonText.Member[]
---@param index integer
---@return string
local function removeMember(text, members, index)
	const member = assert(members[index])
	const comma = skipSpace(text, member.valueTo + 1)
	const hasComma = text:sub(comma, comma) == ","
	const tail = afterComment(text, (hasComma and comma or member.valueTo) + 1)
	if index < #members then
		-- What stands above the next entry belongs to that one.
		return text:sub(1, member.from - 1) .. text:sub(text:find("%S", tail) or tail)
	end

	const before = assert(members[index - 1])
	const separator = skipSpace(text, before.valueTo + 1)
	return text:sub(1, hasComma and separator or separator - 1)
		.. text:sub(separator + 1, afterComment(text, separator + 1) - 1) .. text:sub(tail)
end

--- Removes one field. Nothing changes if it is not there.
---@param text string
---@param path string[]
---@return string
function jsonText.remove(text, path)
	local open = skipSpace(text, 1)
	for depth, name in ipairs(path) do
		const members, close = readMembers(text, open)
		const index = indexOf(members, name)
		const member = index and members[index]
		if not index or not member then return text end
		if depth == #path then
			return #members == 1 and text:sub(1, open) .. text:sub(close) or removeMember(text, members, index)
		end
		open = member.valueFrom
	end
	return text
end

return jsonText
