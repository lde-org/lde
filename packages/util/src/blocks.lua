--- What MD5 and SHA-256 have in common: they read a message in blocks of 64 bytes, and end it with a bit, zeros
--- and its length.
const ffi = require("ffi")

const Bytes = ffi.typeof("const uint8_t *")
const Words = ffi.typeof("const int32_t *")
const TailBytes = ffi.typeof("uint8_t[128]")
const TailWords = ffi.typeof("int32_t *")

-- Used again for each message, as nothing else runs while one is hashed.
const tail = TailBytes()
const tailWords = ffi.cast(TailWords, tail)

--- Calls `compress` for each block, with the words of the message and the index of the first one of the block.
--- Nothing is copied but the end of the message.
---@param message string
---@param isBigEndian boolean # How the length is written.
---@param compress fun(words: ffi.ptr<ffi.int32_t>, first: integer)
local function eachBlock(message, isBigEndian, compress)
	const size = #message
	const rest = size % 64
	const words = ffi.cast(Words, message)
	for first = 0, (size - rest) / 4 - 1, 16 do compress(words, first) end

	ffi.fill(tail, ffi.sizeof(tail))
	ffi.copy(tail, ffi.cast(Bytes, message) + (size - rest), rest)
	tail[rest] = 0x80
	const last = rest < 56 ? 15 : 31
	const low, high = bit.tobit(size * 8), math.floor(size / 0x20000000)
	tailWords[last - 1] = isBigEndian ? bit.bswap(high) : low
	tailWords[last] = isBigEndian ? bit.bswap(low) : high
	for first = 0, last, 16 do compress(tailWords, first) end
end

return eachBlock
