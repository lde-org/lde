--- Reads as much of Lua as is needed to find annotations and the `end` of a function: words and comments. Strings
--- and all else are skipped.
const QUOTE, APOSTROPHE, DASH, BRACKET, BACKSLASH = 34, 39, 45, 91, 92

---@class lde.exports.Token
---@field kind "word" | "comment"
---@field text string
---@field from integer
---@field to integer

const tokens = {}

---@param source string
---@param at integer
---@return integer? to # The last character of the `[[...]]` which starts here.
local function skipLong(source, at)
	const level = source:match("^%[(=*)%[", at)
	if not level then return nil end
	return select(2, source:find("]" .. level .. "]", at + #level + 2, true)) or #source
end

---@param source string
---@param at integer # Of the quote.
---@return integer to
local function skipShort(source, at)
	const stop = source:byte(at) == QUOTE and '[\\"\n]' or "[\\'\n]"
	local found = source:find(stop, at + 1)
	while found and source:byte(found) == BACKSLASH do found = source:find(stop, found + 2) end
	return found or #source
end

--- The next word, or the next comment that ends with its line.
---@param source string
---@param at integer
---@return lde.exports.Token?
function tokens.next(source, at)
	while true do
		const from = source:find("[%a_\"'%-%[]", at)
		if not from then return nil end
		const byte = source:byte(from)
		if byte == QUOTE or byte == APOSTROPHE then
			at = skipShort(source, from) + 1
		elseif byte == BRACKET then
			at = (skipLong(source, from) or from) + 1
		elseif byte == DASH then
			const isComment = source:byte(from + 1) == DASH
			const long = isComment and skipLong(source, from + 2)
			if isComment and not long then
				const to = (source:find("\n", from, true) or #source + 1) - 1
				return { kind = "comment", text = source:sub(from, to), from = from, to = to }
			end
			at = (long or from) + 1
		else
			const _, to = source:find("^[%w_]+", from)
			return { kind = "word", text = source:sub(from, to), from = from, to = to or from }
		end
	end
end

---@param source string
---@param at integer
---@return integer
function tokens.lineOf(source, at)
	return select(2, source:sub(1, at):gsub("\n", "")) + 1
end

return tokens
