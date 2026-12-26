--- Windows: 64-bit PE images.
const ffi = require("ffi")

const errors = require("lde-core.base.error")

ffi.cdef[[
typedef struct {
	uint8_t skipped[60];
	uint32_t headerOffset;
} lde_pe_dos_header;

typedef struct {
	uint32_t signature;
	uint16_t machine;
	uint16_t sectionCount;
	uint32_t skipped[3];
	uint16_t optionalSize;
	uint16_t flags;
} lde_pe_header;

typedef struct {
	uint16_t magic;
	uint8_t skipped[106];
	uint32_t directoryCount;
	uint32_t exportsAddress;
	uint32_t exportsSize;
} lde_pe64_optional_header;

typedef struct {
	char name[8];
	uint32_t memorySize;
	uint32_t address;
	uint32_t fileSize;
	uint32_t fileOffset;
	uint32_t skipped[3];
	uint32_t flags;
} lde_pe_section;

typedef struct {
	uint32_t skipped[5];
	uint32_t functionCount;
	uint32_t nameCount;
	uint32_t functions;
	uint32_t names;
	uint32_t ordinals;
} lde_pe_exports;
]]

const DosHeader = ffi.typeof("lde_pe_dos_header")
const Header = ffi.typeof("lde_pe_header")
const OptionalHeader = ffi.typeof("lde_pe64_optional_header")
const Section = ffi.typeof("lde_pe_section")
const Exports = ffi.typeof("lde_pe_exports")
const Address = ffi.typeof("uint32_t") ---@type ffi.ctype<ffi.uint32_t>
const Ordinal = ffi.typeof("uint16_t") ---@type ffi.ctype<ffi.uint16_t>

const SIGNATURE = 0x4550 -- "PE\0\0"
const MAGIC_64 = 0x20b
const IS_CODE = 0x20000000

---@class lde.library.PeImage
---@field view lde.library.View
---@field sections ffi.ptr<lde_pe_section>
---@field sectionCount integer
---@field exportsStart integer
---@field exportsEnd integer
const Image = {}
Image.__index = Image

---@param view lde.library.View
---@return lde.library.PeImage
local function open(view)
	const offset = view:array(DosHeader, 0, 1, "DOS header")[0].headerOffset
	const header = view:array(Header, offset, 1, "PE header")[0]
	if header.signature ~= SIGNATURE then errors.raise("not a PE image") end
	const optionalOffset = offset + assert(ffi.sizeof(Header))
	const optional = view:array(OptionalHeader, optionalOffset, 1, "PE optional header")[0]
	if optional.magic ~= MAGIC_64 or header.optionalSize < assert(ffi.sizeof(OptionalHeader)) then
		errors.raise("not a PE32+ image")
	end
	const start = optional.directoryCount > 0 and optional.exportsAddress or 0
	return setmetatable({
		view = view,
		sections = view:array(Section, optionalOffset + header.optionalSize, header.sectionCount, "PE section header"),
		sectionCount = header.sectionCount,
		exportsStart = start,
		exportsEnd = start + optional.exportsSize,
	}, Image)
end

--- The section that an address in memory belongs to.
---@param address integer
---@return lde_pe_section?
function Image:findSection(address)
	for index = 0, self.sectionCount - 1 do
		const section = self.sections[index]
		const size = math.max(section.memorySize, section.fileSize)
		if address >= section.address and address < section.address + size then return section end
	end
	return nil
end

--- Where in the file an address in memory is from.
---@param address integer
---@return integer? offset
function Image:toOffset(address)
	const section = self:findSection(address)
	return section and section.fileOffset + (address - section.address)
end

---@generic T: ffi.cdata*
---@param ctype ffi.ctype<T>
---@param address integer
---@param count integer
---@param name string
---@return ffi.ptr<T>
function Image:array(ctype, address, count, name)
	const offset = self:toOffset(address)
	if not offset then errors.raise(name .. " is not mapped") end
	return self.view:array(ctype, offset, count, name)
end

---@param view lde.library.View
---@return lde.library.Exports
local function read(view)
	const image = open(view)
	if image.exportsStart == 0 then return {} end
	const directory = image:array(Exports, image.exportsStart, 1, "PE export directory")[0]
	const count = directory.nameCount
	if count == 0 then return {} end
	const names = image:array(Address, directory.names, count, "PE export name table")
	const ordinals = image:array(Ordinal, directory.ordinals, count, "PE export ordinal table")
	const functions = image:array(Address, directory.functions, directory.functionCount, "PE export function table")

	const exports = {} ---@type lde.library.Exports
	for index = 0, count - 1 do
		if ordinals[index] >= directory.functionCount then errors.raise("PE export ordinal out of bounds") end
		const address = functions[ordinals[index]]
		-- An address inside of the export directory is the name of something in another library.
		const isForwarded = address >= image.exportsStart and address < image.exportsEnd
		const section = not isForwarded and image:findSection(address)
		const nameOffset = image:toOffset(names[index])
		const name = section and nameOffset and view:name(nameOffset, view.size)
		if name then exports[name] = section.flags & IS_CODE ~= 0 and "func" or "data" end
	end
	return exports
end

---@type lde.library.Format
return { magic = "MZ", read = read }
