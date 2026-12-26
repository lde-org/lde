--- Random things which are the same again for the same seed, on each system.
---@class fuzz.Random
---@field private state number
const Random = {}
Random.__index = Random

const MODULUS = 2147483647

---@param seed integer
---@return fuzz.Random
function Random.new(seed)
	const self = setmetatable({ state = seed % (MODULUS - 1) + 1 }, Random)
	-- Seeds next to each other begin in a similar way.
	for _ = 1, 10 do self:number(1, 2) end
	return self
end

---@param first integer
---@param last integer
---@return integer
function Random:number(first, last)
	self.state = self.state * 48271 % MODULUS
	return first + math.floor(self.state / MODULUS * (last - first + 1))
end

---@param percent integer
---@return boolean
function Random:chance(percent) return self:number(1, 100) <= percent end

---@generic T
---@param list T[]
---@return T
function Random:pick(list) return assert(list[self:number(1, #list)]) end

const ODD = {
	"", " ", ".", "..", "/", "../..", "~", "-", "--", "-x", "--help", "\0", "\n", "a b", "'", '"', "$(id)", "%s%d%n", "\\", "*", "?",
	"äöü", "日本", "\255\254", "null", "true", "0", "-1", "1e999", "nan", ("x"):rep(300), ("a/"):rep(80), "con", "init", "lde", "a.b.c",
	"rocks:", "gh:", "gh:a", "gh:a/b", "rocks:x@", "@", "x@^", "https://", "file:///etc", "git+ssh://x", "[", "]", "{", "%", "\27[31m",
}
const LETTERS = "abcdefghijklmnopqrstuvwxyz0123456789-_./@:^~=<>*#$%&!?\"'\\ \t\n{}[]()"

--- Something nobody would write.
---@return string
function Random:text()
	if self:chance(70) then return self:pick(ODD) end
	const parts = {} ---@type string[]
	for index = 1, self:number(1, 20) do
		const at = self:number(1, #LETTERS)
		parts[index] = LETTERS:sub(at, at)
	end
	return table.concat(parts)
end

--- Changes a text a little: takes away, doubles or replaces some of it.
---@param text string
---@return string
function Random:mutate(text)
	for _ = 1, self:number(1, 3) do
		const from = self:number(1, #text + 1)
		const to = math.min(#text, from + self:number(0, 12))
		const kind = self:number(1, 4)
		const middle = kind == 1 and "" or kind == 2 and text:sub(from, to):rep(2) or kind == 3 and self:text() or string.char(self:number(0, 255))
		text = text:sub(1, from - 1) .. middle .. text:sub(to + 1)
	end
	return text
end

return Random
