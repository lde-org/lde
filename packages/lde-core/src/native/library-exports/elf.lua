--- Linux, the BSDs and Android: 64-bit ELF files.
const ffi = require("ffi")

const errors = require("lde-core.base.error")

ffi.cdef[[
typedef struct {
	uint8_t magic[4];
	uint8_t bits;
	uint8_t byteOrder;
	uint8_t skipped[34];
	uint64_t sectionsOffset;
	uint32_t flags;
	uint16_t sizes[3];
	uint16_t sectionSize;
	uint16_t sectionCount;
	uint16_t namesSection;
} lde_elf64_header;

typedef struct {
	uint32_t name;
	uint32_t type;
	uint64_t flags;
	uint64_t address;
	uint64_t offset;
	uint64_t size;
	uint32_t link;
	uint32_t info;
	uint64_t alignment;
	uint64_t entrySize;
} lde_elf64_section;

typedef struct {
	uint32_t name;
	uint8_t info;
	uint8_t visibility;
	uint16_t section;
	uint64_t value;
	uint64_t size;
} lde_elf64_symbol;
]]

const Header = ffi.typeof("lde_elf64_header")
const Section = ffi.typeof("lde_elf64_section")
const Symbol = ffi.typeof("lde_elf64_symbol")

const BITS_64, LITTLE_ENDIAN = 2, 1
const ALL_SYMBOLS, STRING_TABLE, DYNAMIC_SYMBOLS = 2, 3, 11
const GLOBAL, WEAK = 1, 2
const DEFAULT, PROTECTED = 0, 3

--- By the type of a symbol: an object, a function, a common or thread-local variable, an indirect function.
---@type table<integer, lde.library.Kind>
const KINDS = { [1] = "data", [2] = "func", [5] = "data", [6] = "data", [10] = "func" }

---@param view lde.library.View
---@return ffi.ptr<lde_elf64_section>? sections # nil if there are none.
---@return integer count
local function readSections(view)
	const header = view:array(Header, 0, 1, "ELF header")[0]
	if header.bits ~= BITS_64 then errors.raise("not a 64-bit ELF file") end
	if header.byteOrder ~= LITTLE_ENDIAN then errors.raise("not a little-endian ELF file") end

	const offset = tonumber(header.sectionsOffset)
	if offset == 0 then return nil, 0 end
	if header.sectionSize ~= ffi.sizeof(Section) then errors.raise("invalid ELF section header size") end
	-- The first section says how many there are if the number is too large for the header.
	const count = header.sectionCount ~= 0 and header.sectionCount
		or tonumber(view:array(Section, offset, 1, "ELF section header")[0].size)
	return view:array(Section, offset, count, "ELF section header"), count
end

--- What each library has to start and end it. The linkers of FreeBSD and Alpine export them as well.
const OF_THE_LINKER = { _init = true, _fini = true } ---@type table<string, true>

---@param symbol lde_elf64_symbol
---@return boolean
local function isExported(symbol)
	const binding, visibility = symbol.info >> 4, symbol.visibility & 3
	return symbol.section ~= 0 and (binding == GLOBAL or binding == WEAK)
		and (visibility == DEFAULT or visibility == PROTECTED)
end

--- Whether no other object file may have the same name. Of weak ones, there may be many.
---@param symbol lde_elf64_symbol
---@return boolean
local function isOnlyOne(symbol) return symbol.section ~= 0 and symbol.info >> 4 == GLOBAL end

---@param view lde.library.View
---@param table lde_elf64_section
---@param names lde_elf64_section
---@param isWanted fun(symbol: lde_elf64_symbol): boolean
---@return lde.library.Exports
local function readSymbols(view, table, names, isWanted)
	const count = math.floor(tonumber(table.size) / assert(ffi.sizeof(Symbol)))
	const symbols = view:array(Symbol, tonumber(table.offset), count, "ELF symbol table")
	const namesOffset = tonumber(names.offset)
	const namesEnd = namesOffset + tonumber(names.size)
	if namesEnd > view.size then errors.raise("ELF string table out of bounds") end

	const exports = {} ---@type lde.library.Exports
	for index = 0, count - 1 do
		const symbol = symbols[index]
		const kind = KINDS[symbol.info & 15]
		const name = kind and isWanted(symbol) and view:name(namesOffset + symbol.name, namesEnd)
		if name and not OF_THE_LINKER[name] then exports[name] = kind end
	end
	return exports
end

---@param view lde.library.View
---@param wanted integer # Which table.
---@param isWanted fun(symbol: lde_elf64_symbol): boolean
---@return lde.library.Exports
local function readTable(view, wanted, isWanted)
	const sections, count = readSections(view)
	if not sections then return {} end
	for index = 0, count - 1 do
		const section = sections[index]
		if section.type == wanted and section.link < count and sections[section.link].type == STRING_TABLE then
			return readSymbols(view, section, sections[section.link], isWanted)
		end
	end
	return {}
end

---@type lde.library.Format
return {
	magic = "\127ELF",
	---@param view lde.library.View
	read = function(view) return readTable(view, DYNAMIC_SYMBOLS, isExported) end,
	---@param view lde.library.View
	readObject = function(view) return readTable(view, ALL_SYMBOLS, isOnlyOne) end,
}
