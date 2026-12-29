--- What the text of a C source says about the files it is compiled with.
const util = require("util")

--- What a file has in it which the compiler looks up. nil if it cannot be told.
---@class lde.build.SourceText
---@field digest string
---@field names string[] # Of the files it includes, or asks for.

const sourceText = {}

--- 128 bits, as nobody looks at the content again.
---@param text string
---@return string
function sourceText.digest(text) return util.hash(text) .. util.hash(text, 1) end

--- The time, files which the assembler or the compiler puts in as they are, and another way to write `#`.
const UNTOLD = { "__DATE__", "__TIME__", "__TIMESTAMP__", ".incbin", "__has_embed", "%:" }

--- Every `#` of a source, and what may begin a directive there: a comment may have some as well.
---@param text string
---@param add fun(name: string)
---@return boolean isKnown # False if a name comes from a macro, or is written in a way that nobody uses.
local function readDirectives(text, add)
	local at = text:find("#", 1, true)
	while at do
		const word, after = text:match("^[ \t]*([%a_/\\]?[%a_]*)[ \t]*()", at + 1)
		if word:sub(1, 7) == "include" or word == "import" then
			const name = text:match('^["<]([^">\n]+)[">]', after)
			const before = text:sub(math.max(1, at - 200), at - 1)
			if name then
				add(name)
			elseif text:find("^[%a_/\\]", after) and (before:find("^[ \t]*$") or before:find("[\n/][ \t]*$")) then
				return false
			end
		elseif word == "embed" or word:find("^[/\\]") then
			return false
		end
		at = text:find("#", after, true)
	end
	return true
end

---@param text string
---@param add fun(name: string)
---@return boolean isKnown
local function readQuestions(text, add)
	local at = text:find("__has_include", 1, true)
	while at do
		const open, after = text:match("^__has_include[_next]*%s*(%(?)%s*()", at)
		const name = open == "(" and text:match('^["<]([^">\n]+)[">]', after)
		if name then add(name) elseif open == "(" and text:find("^[%a_/\\]", after) then return false end
		at = text:find("__has_include", after, true)
	end
	return true
end

---@param text string
---@return lde.build.SourceText?
function sourceText.inspect(text)
	for _, word in ipairs(UNTOLD) do
		if text:find(word, 1, true) then return nil end
	end
	const names, isKnown = {}, {} ---@type string[], table<string, true>
	---@param name string
	local function add(name)
		if not isKnown[name] then names[#names + 1] = name end
		isKnown[name] = true
	end
	if not readDirectives(text, add) or not readQuestions(text, add) then return nil end
	return { digest = sourceText.digest(text), names = names }
end

return sourceText
