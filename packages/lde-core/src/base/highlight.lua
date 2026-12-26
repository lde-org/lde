--- Colors for a line of Lua code.
const ansi = require("ansi")

const KEYWORDS = {} ---@type table<string, boolean>
for word in ([[
	and break const continue do else elseif end false for function goto if in local nil not or repeat return then
	true until while
]]):gmatch("%a+") do KEYWORDS[word] = true end

--- What a token may look like. The first pattern that matches wins.
---@type { pattern: string, color: ansi.Style }[]
const TOKENS = {
	{ pattern = "^%-%-.*", color = "gray" },
	{ pattern = "^0[xX]%x*", color = "yellow" },
	{ pattern = "^%.?%d[%d%.eExX_]*", color = "yellow" },
	{ pattern = "^[-+*/%%^#&|~<>=()%[%]{};:,.]", color = "blue" },
}

--- The last character of a string that starts at `start`. It may have no end.
---@param line string
---@param start integer
---@return integer
local function findStringEnd(line, start)
	const quote = line:sub(start, start)
	local index = start + 1
	while index <= #line do
		const character = line:sub(index, index)
		if character == quote then return index end
		index += character == "\\" ? 2 : 1
	end
	return #line
end

---@param line string
---@param start integer
---@return string token
---@return ansi.Style? color
local function readToken(line, start)
	if line:find("^[\"']", start) then return line:sub(start, findStringEnd(line, start)), "green" end
	const word = line:match("^[%a_][%w_]*", start)
	if word then return word, KEYWORDS[word] and "magenta" or nil end
	for _, kind in ipairs(TOKENS) do
		const token = line:match(kind.pattern, start)
		if token then return token, kind.color end
	end
	return line:sub(start, start)
end

---@param line string
---@return string
local function highlight(line)
	const parts = {} ---@type string[]
	local position = 1
	while position <= #line do
		const token, color = readToken(line, position)
		parts[#parts + 1] = color and ansi.colorize(color, token) or token
		position += #token
	end
	return table.concat(parts)
end

return highlight
