--- MD5 (RFC 1321). Rockspecs name the MD5 sum of their source.
const ffi = require("ffi")

const eachBlock = require("util.blocks")

const rol, tobit = bit.rol, bit.tobit
const Words = ffi.typeof("int32_t[?]")

const CONSTANTS = Words(64)
for i = 0, 63 do CONSTANTS[i] = tobit(math.floor(math.abs(math.sin(i + 1)) * 0x100000000)) end

const state = Words(4)

---@alias lde.md5.Step fun(a: integer, b: integer, c: integer, d: integer, word: integer, shift: integer): integer

-- What the RFC calls F, G, H and I. Each of the four is used for 16 steps.
const stepF = |a, b, c, d, word, shift| -> tobit(b + rol(a + (d ~ (b & (c ~ d))) + word, shift)) ---@type lde.md5.Step
const stepG = |a, b, c, d, word, shift| -> tobit(b + rol(a + (c ~ (d & (b ~ c))) + word, shift)) ---@type lde.md5.Step
const stepH = |a, b, c, d, word, shift| -> tobit(b + rol(a + (b ~ c ~ d) + word, shift)) ---@type lde.md5.Step
const stepI = |a, b, c, d, word, shift| -> tobit(b + rol(a + (c ~ (b | ~d)) + word, shift)) ---@type lde.md5.Step

-- Four steps at once, as the names have changed their places once around by then. This is faster than moving the
-- values from one to the next in each step.
---@param words ffi.ptr<ffi.int32_t>
---@param first integer
local function compress(words, first)
	local a, b, c, d = state[0], state[1], state[2], state[3]
	for i = 0, 15, 4 do
		a = stepF(a, b, c, d, CONSTANTS[i] + words[first + i], 7)
		d = stepF(d, a, b, c, CONSTANTS[i + 1] + words[first + i + 1], 12)
		c = stepF(c, d, a, b, CONSTANTS[i + 2] + words[first + i + 2], 17)
		b = stepF(b, c, d, a, CONSTANTS[i + 3] + words[first + i + 3], 22)
	end
	for i = 16, 31, 4 do
		a = stepG(a, b, c, d, CONSTANTS[i] + words[first + ((5 * i + 1) & 15)], 5)
		d = stepG(d, a, b, c, CONSTANTS[i + 1] + words[first + ((5 * i + 6) & 15)], 9)
		c = stepG(c, d, a, b, CONSTANTS[i + 2] + words[first + ((5 * i + 11) & 15)], 14)
		b = stepG(b, c, d, a, CONSTANTS[i + 3] + words[first + ((5 * i + 16) & 15)], 20)
	end
	for i = 32, 47, 4 do
		a = stepH(a, b, c, d, CONSTANTS[i] + words[first + ((3 * i + 5) & 15)], 4)
		d = stepH(d, a, b, c, CONSTANTS[i + 1] + words[first + ((3 * i + 8) & 15)], 11)
		c = stepH(c, d, a, b, CONSTANTS[i + 2] + words[first + ((3 * i + 11) & 15)], 16)
		b = stepH(b, c, d, a, CONSTANTS[i + 3] + words[first + ((3 * i + 14) & 15)], 23)
	end
	for i = 48, 63, 4 do
		a = stepI(a, b, c, d, CONSTANTS[i] + words[first + ((7 * i) & 15)], 6)
		d = stepI(d, a, b, c, CONSTANTS[i + 1] + words[first + ((7 * i + 7) & 15)], 10)
		c = stepI(c, d, a, b, CONSTANTS[i + 2] + words[first + ((7 * i + 14) & 15)], 15)
		b = stepI(b, c, d, a, CONSTANTS[i + 3] + words[first + ((7 * i + 21) & 15)], 21)
	end
	state[0], state[1] = tobit(state[0] + a), tobit(state[1] + b)
	state[2], state[3] = tobit(state[2] + c), tobit(state[3] + d)
end

const md5 = {}

---@param message string
---@return string # 32 hexadecimal digits.
function md5.sumhexa(message)
	state[0], state[1], state[2], state[3] = 0x67452301, tobit(0xefcdab89), tobit(0x98badcfe), 0x10325476
	eachBlock(message, false, compress)
	const digits = {} ---@type string[]
	for i = 0, 3 do digits[i + 1] = bit.tohex(bit.bswap(state[i])) end
	return table.concat(digits)
end

return md5
