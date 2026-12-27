--- Some modules bring a function of a newer Lua themselves, which LuaJIT has as well. The linker of Apple refuses a second one,
--- and has no option for that. If the ones of lde are weak, it takes the other.
const ffi = require("ffi")
const fs = require("fs")

const uniqueSuffix = require("util.system").uniqueSuffix

const AR_START, AR_HEADER = "!<arch>\n", 60
const MACH_O_64, MACH_HEADER, SYMBOL_TABLE = 0xfeedfacf, 32, 2
const SYMBOL_SIZE, EXTERNAL, KIND, IN_SECTION, WEAK = 16, 0x01, 0x0e, 0x0e, 0x80

---@param bytes ffi.ptr<ffi.uint8_t>
---@param at integer
---@return integer
local function read32(bytes, at) return tonumber(ffi.cast("uint32_t *", bytes + at)[0]) or 0 end

--- Marks what an object file defines.
---@param bytes ffi.ptr<ffi.uint8_t>
---@param start integer
---@return boolean hasChanged
local function weaken(bytes, start)
	if read32(bytes, start) ~= MACH_O_64 then return false end
	local command, hasChanged = start + MACH_HEADER, false
	for _ = 1, read32(bytes, start + 16) do
		if read32(bytes, command) == SYMBOL_TABLE then
			const first = start + read32(bytes, command + 8)
			for index = 0, read32(bytes, command + 12) - 1 do
				const symbol = first + index * SYMBOL_SIZE
				const kind, flags = tonumber(bytes[symbol + 4]) or 0, tonumber(bytes[symbol + 6]) or 0
				const isDefined = bit.band(kind, EXTERNAL) ~= 0 and bit.band(kind, KIND) == IN_SECTION
				if isDefined and bit.band(flags, WEAK) == 0 then
					bytes[symbol + 6] = bit.bor(flags, WEAK)
					hasChanged = true
				end
			end
		end
		command += read32(bytes, command + 4)
	end
	return hasChanged
end

--- Does nothing if that was done before.
---@param file string # An archive of Apple's kind.
return function(file)
	const content = fs.read(file)
	if not content or content:sub(1, #AR_START) ~= AR_START then return end
	const bytes = ffi.new("uint8_t[?]", #content) ---@type ffi.ptr<ffi.uint8_t>
	ffi.copy(bytes, content, #content)
	local at, hasChanged = #AR_START, false
	while at + AR_HEADER <= #content do
		const header = content:sub(at + 1, at + AR_HEADER)
		const size = tonumber(header:match("^%d+", 49)) or 0
		-- A long name is a part of what follows.
		const nameSize = tonumber(header:match("^#1/(%d+)")) or 0
		if size - nameSize > MACH_HEADER and weaken(bytes, at + AR_HEADER + nameSize) then hasChanged = true end
		at += AR_HEADER + size + size % 2
	end
	if not hasChanged then return end
	-- Another lde may read it now.
	const staged = file .. ".tmp" .. uniqueSuffix()
	if not (fs.write(staged, ffi.string(bytes, #content)) and fs.move(staged, file)) then fs.delete(staged) end
end
