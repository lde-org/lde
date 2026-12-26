--- SHA-256 (FIPS 180-4). What lde downloads is checked with it.
const ffi = require("ffi")

const eachBlock = require("util.blocks")

const bswap, ror, rshift, tobit = bit.bswap, bit.ror, bit.rshift, bit.tobit
const Words = ffi.typeof("int32_t[?]")

---@param values integer[]
---@return ffi.array<ffi.int32_t>
local function toWords(values)
	const words = Words(#values)
	for index, value in ipairs(values) do words[index - 1] = tobit(value) end
	return words
end

const CONSTANTS = toWords({
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
})
const INITIAL = toWords({
	0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
})

const state = Words(8)
const schedule = Words(64)

---@param words ffi.ptr<ffi.int32_t>
---@param first integer
local function fillSchedule(words, first)
	for i = 0, 15 do schedule[i] = bswap(words[first + i]) end
	for i = 16, 63 do
		const x, y = schedule[i - 15], schedule[i - 2]
		schedule[i] = tobit(schedule[i - 16] + schedule[i - 7]
			+ (ror(x, 7) ~ ror(x, 18) ~ rshift(x, 3)) + (ror(y, 17) ~ ror(y, 19) ~ rshift(y, 10)))
	end
end

--- What the standard calls T1.
---@param e integer
---@param f integer
---@param g integer
---@param h integer
---@param i integer
---@return integer
local function mixLower(e, f, g, h, i)
	return tobit(h + CONSTANTS[i] + schedule[i] + (ror(e, 6) ~ ror(e, 11) ~ ror(e, 25)) + (g ~ (e & (f ~ g))))
end

--- T1 and T2 together.
---@param a integer
---@param b integer
---@param c integer
---@param mixed integer
---@return integer
local function mixUpper(a, b, c, mixed)
	return tobit(mixed + (ror(a, 2) ~ ror(a, 13) ~ ror(a, 22)) + ((a & b) | (c & (a | b))))
end

-- Four steps at once, as then only half as many values are moved: this is much faster.
---@param words ffi.ptr<ffi.int32_t>
---@param first integer
local function compress(words, first)
	fillSchedule(words, first)
	local a, b, c, d, e, f, g, h = state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7]
	for i = 0, 63, 4 do
		h = mixLower(e, f, g, h, i)
		d = tobit(d + h)
		h = mixUpper(a, b, c, h)
		g = mixLower(d, e, f, g, i + 1)
		c = tobit(c + g)
		g = mixUpper(h, a, b, g)
		f = mixLower(c, d, e, f, i + 2)
		b = tobit(b + f)
		f = mixUpper(g, h, a, f)
		e = mixLower(b, c, d, e, i + 3)
		a = tobit(a + e)
		e = mixUpper(f, g, h, e)
		a, b, c, d, e, f, g, h = e, f, g, h, a, b, c, d
	end
	state[0], state[1] = tobit(state[0] + a), tobit(state[1] + b)
	state[2], state[3] = tobit(state[2] + c), tobit(state[3] + d)
	state[4], state[5] = tobit(state[4] + e), tobit(state[5] + f)
	state[6], state[7] = tobit(state[6] + g), tobit(state[7] + h)
end

const sha256 = {}

---@param message string
---@return string # 64 hexadecimal digits.
function sha256.sumhexa(message)
	ffi.copy(state, INITIAL, ffi.sizeof(INITIAL))
	eachBlock(message, true, compress)
	const digits = {} ---@type string[]
	for i = 0, 7 do digits[i + 1] = bit.tohex(state[i]) end
	return table.concat(digits)
end

return sha256
