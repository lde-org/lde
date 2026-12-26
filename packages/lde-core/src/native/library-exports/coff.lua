--- Windows: object files. They begin with the processor, as they have no mark of their own.
const ffi = require("ffi")

const errors = require("lde-core.base.error")

ffi.cdef[[
typedef struct {
	uint16_t machine;
	uint16_t sectionCount;
	uint32_t time;
	uint32_t symbolsOffset;
	uint32_t symbolCount;
	uint16_t optionalSize;
	uint16_t flags;
} lde_coff_header;

typedef struct {
	uint8_t skipped[36];
	uint32_t flags;
} lde_coff_section;

#pragma pack(push, 1)
typedef struct {
	uint32_t zero;
	uint32_t nameOffset;
	uint32_t value;
	int16_t section;
	uint16_t type;
	uint8_t storage;
	uint8_t extraCount;
} lde_coff_symbol;
#pragma pack(pop)
]]

const Header = ffi.typeof("lde_coff_header")
const Section = ffi.typeof("lde_coff_section")
const Symbol = ffi.typeof("lde_coff_symbol")

const EXTERNAL = 2
const FUNCTION = 0x20
const MAY_BE_THERE_TWICE = 0x1000

---@param view lde.library.View
---@return lde.library.Exports
local function readObject(view)
	const header = view:array(Header, 0, 1, "COFF header")[0]
	const sections = view:array(Section, assert(ffi.sizeof(Header)) + header.optionalSize, header.sectionCount, "COFF sections")
	const count, size = header.symbolCount, assert(ffi.sizeof(Symbol))
	const symbols = view:array(Symbol, header.symbolsOffset, count, "COFF symbols")
	const namesStart = header.symbolsOffset + count * size

	const found = {} ---@type lde.library.Exports
	local index = 0
	while index < count do
		const symbol = symbols[index]
		const section = symbol.section
		if section > header.sectionCount then errors.raise("COFF section out of bounds") end
		if symbol.storage == EXTERNAL and section > 0 and sections[section - 1].flags & MAY_BE_THERE_TWICE == 0 then
			-- A short name is there itself, with up to 8 bytes.
			const offset = header.symbolsOffset + index * size
			const name = symbol.zero == 0 and view:name(namesStart + symbol.nameOffset, view.size)
				or symbol.zero ~= 0 and view.data:sub(offset + 1, offset + 8):gsub("%z+$", "")
			if name then found[name] = symbol.type == FUNCTION and "func" or "data" end
		end
		index += 1 + symbol.extraCount
	end
	return found
end

---@return lde.library.Exports
local function read() errors.raise("it is an object file, and no library") end

---@type { x64: lde.library.Format, arm64: lde.library.Format }
return {
	x64 = { magic = "\x64\x86", read = read, readObject = readObject },
	arm64 = { magic = "\x64\xaa", read = read, readObject = readObject },
}
