--- macOS and iOS: 64-bit Mach-O files for one processor.
const ffi = require("ffi")

const errors = require("lde-core.base.error")

ffi.cdef[[
typedef struct {
	uint32_t magic;
	uint32_t skipped[3];
	uint32_t commandCount;
	uint32_t skippedToo[3];
} lde_macho64_header;

typedef struct {
	uint32_t kind;
	uint32_t size;
} lde_macho_command;

typedef struct {
	uint32_t kind;
	uint32_t size;
	uint8_t skipped[56];
	uint32_t sectionCount;
	uint32_t flags;
} lde_macho64_segment;

typedef struct {
	uint8_t skipped[64];
	uint32_t flags;
	uint32_t reserved[3];
} lde_macho64_section;

typedef struct {
	uint32_t kind;
	uint32_t size;
	uint32_t symbolsOffset;
	uint32_t symbolCount;
	uint32_t namesOffset;
	uint32_t namesSize;
} lde_macho_symbol_table;

typedef struct {
	uint32_t name;
	uint8_t type;
	uint8_t section;
	uint16_t description;
	uint64_t value;
} lde_macho64_symbol;
]]

const Header = ffi.typeof("lde_macho64_header")
const Command = ffi.typeof("lde_macho_command")
const Segment = ffi.typeof("lde_macho64_segment")
const Section = ffi.typeof("lde_macho64_section")
const SymbolTable = ffi.typeof("lde_macho_symbol_table")
const Symbol = ffi.typeof("lde_macho64_symbol")

const SEGMENT, SYMBOL_TABLE = 0x19, 0x2
--- Newer systems mark commands which old ones must not ignore.
const KIND_MASK = 0x7fffffff
--- A symbol for debuggers, a private one, what it is, and whether others may use it.
const TYPE_MASK, EXPORTED = 0xe0 | 0x10 | 0x0e | 0x01, 0x0e | 0x01
const PRIVATE, WEAK_DEFINITION = 0x10, 0x80
const HAS_CODE = 0x80000000 | 0x400

---@param view lde.library.View
---@param offset integer
---@param kinds lde.library.Kind[] # What is in each section of the file, where it is added.
local function readSegment(view, offset, kinds)
	const segment = view:array(Segment, offset, 1, "Mach-O segment")[0]
	const start, count = assert(ffi.sizeof(Segment)), segment.sectionCount
	if start + count * assert(ffi.sizeof(Section)) > segment.size then errors.raise("Mach-O sections out of bounds") end
	const sections = view:array(Section, offset + start, count, "Mach-O sections")
	for index = 0, count - 1 do
		kinds[#kinds + 1] = sections[index].flags & HAS_CODE ~= 0 and "func" or "data"
	end
end

---@param view lde.library.View
---@param table lde_macho_symbol_table
---@param kinds lde.library.Kind[]
---@param isObject boolean # Then it is about names which no other object file may have, also private ones.
---@return lde.library.Exports
local function readSymbols(view, table, kinds, isObject)
	const symbols = view:array(Symbol, table.symbolsOffset, table.symbolCount, "Mach-O symbol table")
	const namesEnd = table.namesOffset + table.namesSize
	if namesEnd > view.size then errors.raise("Mach-O string table out of bounds") end

	const exports = {} ---@type lde.library.Exports
	for index = 0, table.symbolCount - 1 do
		const symbol = symbols[index]
		const kind = symbol.type & TYPE_MASK
		const isExported = kind == EXPORTED and not isObject
			or isObject and kind & ~PRIVATE == EXPORTED and symbol.description & WEAK_DEFINITION == 0
		const name = isExported and view:name(table.namesOffset + symbol.name, namesEnd)
		-- Names in C have an underscore in front of them here.
		if name and name ~= "_" then exports[(name:gsub("^_", ""))] = kinds[symbol.section] end
	end
	return exports
end

---@param view lde.library.View
---@param isObject boolean
---@return lde.library.Exports
local function read(view, isObject)
	const kinds = {} ---@type lde.library.Kind[]
	local table ---@type lde_macho_symbol_table?
	local offset = assert(ffi.sizeof(Header))
	for _ = 1, view:array(Header, 0, 1, "Mach-O header")[0].commandCount do
		const command = view:array(Command, offset, 1, "Mach-O load command")[0]
		if command.size < assert(ffi.sizeof(Command)) then errors.raise("invalid Mach-O load command size") end
		const kind = command.kind & KIND_MASK
		if kind == SEGMENT then
			readSegment(view, offset, kinds)
		elseif kind == SYMBOL_TABLE then
			table = view:array(SymbolTable, offset, 1, "Mach-O symbol table command")[0]
		end
		offset += command.size
	end
	return table and readSymbols(view, table, kinds, isObject) or {}
end

---@type lde.library.Format
return {
	magic = "\xcf\xfa\xed\xfe",
	---@param view lde.library.View
	read = function(view) return read(view, false) end,
	---@param view lde.library.View
	readObject = function(view) return read(view, true) end,
}
