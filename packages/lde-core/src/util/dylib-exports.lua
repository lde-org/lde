--- Exported symbols of a native shared library, read without spawning a
--- toolchain program. Symbol-dumping tools are not always available (some
--- toolchains deliberately ship none), so the file is read once into a Lua
--- string and its headers are parsed through ffi struct casts.
---
--- Supported formats: ELF64 (little-endian), PE32+, 64-bit Mach-O and
--- WebAssembly objects. The
--- result maps every export name to "func" or "data", which is what the
--- static-link symbol registry needs to declare it.

const fs = require("fs")
const ffi = require("ffi")
const bit = require("bit")

const sea = require("sea")

ffi.cdef[[
typedef struct {
	uint8_t e_ident[16];
	uint16_t e_type;
	uint16_t e_machine;
	uint32_t e_version;
	uint64_t e_entry;
	uint64_t e_phoff;
	uint64_t e_shoff;
	uint32_t e_flags;
	uint16_t e_ehsize;
	uint16_t e_phentsize;
	uint16_t e_phnum;
	uint16_t e_shentsize;
	uint16_t e_shnum;
	uint16_t e_shstrndx;
} lde_dylib_elf64_ehdr;

typedef struct {
	uint32_t sh_name;
	uint32_t sh_type;
	uint64_t sh_flags;
	uint64_t sh_addr;
	uint64_t sh_offset;
	uint64_t sh_size;
	uint32_t sh_link;
	uint32_t sh_info;
	uint64_t sh_addralign;
	uint64_t sh_entsize;
} lde_dylib_elf64_shdr;

typedef struct {
	uint32_t st_name;
	uint8_t st_info;
	uint8_t st_other;
	uint16_t st_shndx;
	uint64_t st_value;
	uint64_t st_size;
} lde_dylib_elf64_sym;

typedef struct {
	uint16_t e_magic;
	uint8_t e_padding[58];
	uint32_t e_lfanew;
} lde_dylib_dos_header;

typedef struct {
	uint16_t Machine;
	uint16_t NumberOfSections;
	uint32_t TimeDateStamp;
	uint32_t PointerToSymbolTable;
	uint32_t NumberOfSymbols;
	uint16_t SizeOfOptionalHeader;
	uint16_t Characteristics;
} lde_dylib_pe_coff_header;

typedef struct {
	uint32_t VirtualAddress;
	uint32_t Size;
} lde_dylib_pe_data_dir;

typedef struct {
	uint16_t Magic;
	uint8_t MajorLinkerVersion;
	uint8_t MinorLinkerVersion;
	uint32_t SizeOfCode;
	uint32_t SizeOfInitializedData;
	uint32_t SizeOfUninitializedData;
	uint32_t AddressOfEntryPoint;
	uint32_t BaseOfCode;
	uint64_t ImageBase;
	uint32_t SectionAlignment;
	uint32_t FileAlignment;
	uint16_t MajorOperatingSystemVersion;
	uint16_t MinorOperatingSystemVersion;
	uint16_t MajorImageVersion;
	uint16_t MinorImageVersion;
	uint16_t MajorSubsystemVersion;
	uint16_t MinorSubsystemVersion;
	uint32_t Win32VersionValue;
	uint32_t SizeOfImage;
	uint32_t SizeOfHeaders;
	uint32_t CheckSum;
	uint16_t Subsystem;
	uint16_t DllCharacteristics;
	uint64_t SizeOfStackReserve;
	uint64_t SizeOfStackCommit;
	uint64_t SizeOfHeapReserve;
	uint64_t SizeOfHeapCommit;
	uint32_t LoaderFlags;
	uint32_t NumberOfRvaAndSizes;
	lde_dylib_pe_data_dir DataDirectory[16];
} lde_dylib_pe32plus_opt;

typedef struct {
	char Name[8];
	uint32_t VirtualSize;
	uint32_t VirtualAddress;
	uint32_t SizeOfRawData;
	uint32_t PointerToRawData;
	uint32_t PointerToRelocations;
	uint32_t PointerToLinenumbers;
	uint16_t NumberOfRelocations;
	uint16_t NumberOfLinenumbers;
	uint32_t Characteristics;
} lde_dylib_pe_section;

typedef struct {
	uint32_t Characteristics;
	uint32_t TimeDateStamp;
	uint16_t MajorVersion;
	uint16_t MinorVersion;
	uint32_t Name;
	uint32_t Base;
	uint32_t NumberOfFunctions;
	uint32_t NumberOfNames;
	uint32_t AddressOfFunctions;
	uint32_t AddressOfNames;
	uint32_t AddressOfNameOrdinals;
} lde_dylib_pe_export_dir;

typedef struct {
	uint32_t magic;
	int32_t cputype;
	int32_t cpusubtype;
	uint32_t filetype;
	uint32_t ncmds;
	uint32_t sizeofcmds;
	uint32_t flags;
	uint32_t reserved;
} lde_dylib_macho_header64;

typedef struct {
	uint32_t cmd;
	uint32_t cmdsize;
} lde_dylib_macho_load_command;

typedef struct {
	uint32_t cmd;
	uint32_t cmdsize;
	char segname[16];
	uint64_t vmaddr;
	uint64_t vmsize;
	uint64_t fileoff;
	uint64_t filesize;
	int32_t maxprot;
	int32_t initprot;
	uint32_t nsects;
	uint32_t flags;
} lde_dylib_macho_segment64;

typedef struct {
	char sectname[16];
	char segname[16];
	uint64_t addr;
	uint64_t size;
	uint32_t offset;
	uint32_t align;
	uint32_t reloff;
	uint32_t nreloc;
	uint32_t flags;
	uint32_t reserved1;
	uint32_t reserved2;
	uint32_t reserved3;
} lde_dylib_macho_section64;

typedef struct {
	uint32_t cmd;
	uint32_t cmdsize;
	uint32_t symoff;
	uint32_t nsyms;
	uint32_t stroff;
	uint32_t strsize;
} lde_dylib_macho_symtab_command;

typedef struct {
	uint32_t n_strx;
	uint8_t n_type;
	uint8_t n_sect;
	uint16_t n_desc;
	uint64_t n_value;
} lde_dylib_macho_nlist64;

typedef struct { uint32_t value; } lde_dylib_u32;
typedef struct { uint16_t value; } lde_dylib_u16;
]]

local u8Ptr = ffi.typeof("const uint8_t *")
local charPtr = ffi.typeof("const char *")
local u32Ptr = ffi.typeof("const lde_dylib_u32 *")
local u16Ptr = ffi.typeof("const lde_dylib_u16 *")
local elfEhdrPtr = ffi.typeof("const lde_dylib_elf64_ehdr *")
local elfShdrPtr = ffi.typeof("const lde_dylib_elf64_shdr *")
local elfSymPtr = ffi.typeof("const lde_dylib_elf64_sym *")
local dosHeaderPtr = ffi.typeof("const lde_dylib_dos_header *")
local coffHeaderPtr = ffi.typeof("const lde_dylib_pe_coff_header *")
local peOptPtr = ffi.typeof("const lde_dylib_pe32plus_opt *")
local peSectionPtr = ffi.typeof("const lde_dylib_pe_section *")
local peExportDirPtr = ffi.typeof("const lde_dylib_pe_export_dir *")
local machoHeaderPtr = ffi.typeof("const lde_dylib_macho_header64 *")
local machoCommandPtr = ffi.typeof("const lde_dylib_macho_load_command *")
local machoSegmentPtr = ffi.typeof("const lde_dylib_macho_segment64 *")
local machoSectionPtr = ffi.typeof("const lde_dylib_macho_section64 *")
local machoSymtabPtr = ffi.typeof("const lde_dylib_macho_symtab_command *")
local machoNlistPtr = ffi.typeof("const lde_dylib_macho_nlist64 *")

const ELF_MAGIC = 0x464c457f -- "\x7fELF", little-endian
const ELFCLASS64 = 2
const ELFDATA2LSB = 1
const SHT_STRTAB = 3
const SHT_DYNSYM = 11
const STB_GLOBAL = 1
const STB_WEAK = 2
const STT_OBJECT = 1
const STT_FUNC = 2
const STT_COMMON = 5
const STT_TLS = 6
const STT_GNU_IFUNC = 10
const STV_DEFAULT = 0
const STV_PROTECTED = 3

const PE_MAGIC = 0x5a4d -- "MZ"
const PE_SIGNATURE = 0x00004550 -- "PE\0\0"
const PE32PLUS_MAGIC = 0x20b
const IMAGE_SCN_MEM_EXECUTE = 0x20000000
const PE_EXPORT_DIR_INDEX = 0

const MACHO_MAGIC_64 = 0xfeedfacf
const LC_SEGMENT_64 = 0x19
const LC_SYMTAB = 0x2
const N_STAB = 0xe0
const N_PEXT = 0x10
const N_TYPE = 0x0e
const N_SECT = 0x0e
const N_EXT = 0x01
const S_ATTR_PURE_INSTRUCTIONS = 0x80000000
const S_ATTR_SOME_INSTRUCTIONS = 0x00000400
const MACHO_HEADER64_SIZE = 32
const MACHO_SEGMENT64_SIZE = 72
const MACHO_SECTION64_SIZE = 80
const MACHO_NLIST64_SIZE = 16

---@param data string # the file content; callers keep it alive
---@param raw ffi.cdata* # pointer to its first byte
---@param offset integer
---@param size integer
local function readCString(data, raw, offset, size)
	if size <= 0 or offset < 0 or offset >= #data then return nil end
	const available = math.min(size, #data - offset)
	if available <= 0 then return nil end
	-- ffi.string with a length copies the bytes verbatim (including NULs), so
	-- cut the name at the terminator while staying inside the bounded region.
	const text = ffi.string(ffi.cast(charPtr, raw + offset), available)
	const stop = text:find("\0", 1, true)
	if not stop then return nil end
	return text:sub(1, stop - 1)
end

---@param data string
---@param raw ffi.cdata*
---@param length integer
---@return { [string]: "func" | "data" }?
---@return string? err
local function parseElf(data, raw, length)
	if length < ffi.sizeof("lde_dylib_elf64_ehdr") then return nil, "truncated ELF header" end
	const header = ffi.cast(elfEhdrPtr, raw)
	if header.e_ident[4] ~= ELFCLASS64 then return nil, "not a 64-bit ELF file" end
	if header.e_ident[5] ~= ELFDATA2LSB then return nil, "not a little-endian ELF file" end

	const shoff = tonumber(header.e_shoff)
	const shentsize = tonumber(header.e_shentsize)
	local shnum = tonumber(header.e_shnum)
	if shnum == 0 then
		-- Extended section numbering: section 0's sh_size holds the count.
		if shoff == 0 or shoff + ffi.sizeof("lde_dylib_elf64_shdr") > length then
			return {}
		end
		shnum = tonumber(ffi.cast(elfShdrPtr, raw + shoff).sh_size)
	end
	if shoff == 0 or shnum == 0 then return {} end
	if shentsize < ffi.sizeof("lde_dylib_elf64_shdr") then return nil, "invalid ELF section header size" end

	---@class lde.dylib.ElfSection
	---@field type integer
	---@field offset integer
	---@field size integer
	---@field link integer
	---@field entsize integer

	---@type lde.dylib.ElfSection[]
	const sections = {}
	for i = 0, shnum - 1 do
		const at = shoff + i * shentsize
		if at + ffi.sizeof("lde_dylib_elf64_shdr") > length then
			return nil, "ELF section header out of bounds"
		end
		const sh = ffi.cast(elfShdrPtr, raw + at)
		sections[i + 1] = {
			type = tonumber(sh.sh_type),
			offset = tonumber(sh.sh_offset),
			size = tonumber(sh.sh_size),
			link = tonumber(sh.sh_link),
			entsize = tonumber(sh.sh_entsize),
		}
	end

	---@type { [string]: "func" | "data" }
	const exports = {}
	for _, section in ipairs(sections) do
		if section.type == SHT_DYNSYM then
			const strtab = sections[section.link + 1]
			if strtab and strtab.type == SHT_STRTAB then
				if strtab.offset + strtab.size > length then
					return nil, "ELF string table out of bounds"
				end
				const entsize = section.entsize > 0 and section.entsize or ffi.sizeof("lde_dylib_elf64_sym")
				if entsize < ffi.sizeof("lde_dylib_elf64_sym") then
					return nil, "invalid ELF symbol size"
				end
				if section.offset + section.size > length then
					return nil, "ELF symbol table out of bounds"
				end
				const count = math.floor(section.size / entsize)
				for i = 0, count - 1 do
					const at = section.offset + i * entsize
					if at + ffi.sizeof("lde_dylib_elf64_sym") > length then
						return nil, "ELF symbol out of bounds"
					end
					const sym = ffi.cast(elfSymPtr, raw + at)
					const info = tonumber(sym.st_info)
					const binding = bit.rshift(info, 4)
					const symbolType = bit.band(info, 0xf)
					const visibility = bit.band(tonumber(sym.st_other), 0x3)
					if (binding == STB_GLOBAL or binding == STB_WEAK)
						and tonumber(sym.st_shndx) ~= 0
						and (visibility == STV_DEFAULT or visibility == STV_PROTECTED) then
						local kind
						if symbolType == STT_FUNC or symbolType == STT_GNU_IFUNC then
							kind = "func"
						elseif symbolType == STT_OBJECT
							or symbolType == STT_TLS
							or symbolType == STT_COMMON then
							kind = "data"
						end
						if kind then
							const nameOffset = tonumber(sym.st_name)
							if nameOffset < strtab.size then
								const name = readCString(data, raw, strtab.offset + nameOffset,
									strtab.size - nameOffset)
								if name and name ~= "" then exports[name] = kind end
							end
						end
					end
				end
			end
		end
	end
	return exports
end

---@param data string
---@param raw ffi.cdata*
---@param length integer
---@return { [string]: "func" | "data" }?
---@return string? err
local function parsePe(data, raw, length)
	if length < ffi.sizeof("lde_dylib_dos_header") then return nil, "truncated DOS header" end
	const dos = ffi.cast(dosHeaderPtr, raw)
	if dos.e_magic ~= PE_MAGIC then return nil, "not a PE image" end
	const pe = tonumber(dos.e_lfanew)
	if pe < 0 or pe + 24 > length then return nil, "PE header out of bounds" end
	if ffi.cast(u32Ptr, raw + pe).value ~= PE_SIGNATURE then return nil, "not a PE image" end

	const coff = ffi.cast(coffHeaderPtr, raw + pe + 4)
	const sectionCount = tonumber(coff.NumberOfSections)
	const optionalSize = tonumber(coff.SizeOfOptionalHeader)
	const optionalOffset = pe + 24
	if optionalSize < ffi.sizeof("lde_dylib_pe32plus_opt")
		or optionalOffset + ffi.sizeof("lde_dylib_pe32plus_opt") > length then
		return nil, "PE optional header is not PE32+"
	end
	const optional = ffi.cast(peOptPtr, raw + optionalOffset)
	if optional.Magic ~= PE32PLUS_MAGIC then return nil, "not a PE32+ image" end

	---@class lde.dylib.PeSection
	---@field va integer
	---@field vsize integer
	---@field raw integer
	---@field rawSize integer
	---@field characteristics integer

	---@type lde.dylib.PeSection[]
	const sections = {}
	const sectionTable = optionalOffset + optionalSize
	for i = 0, sectionCount - 1 do
		const at = sectionTable + i * ffi.sizeof("lde_dylib_pe_section")
		if at + ffi.sizeof("lde_dylib_pe_section") > length then
			return nil, "PE section header out of bounds"
		end
		const section = ffi.cast(peSectionPtr, raw + at)
		sections[i + 1] = {
			va = tonumber(section.VirtualAddress),
			vsize = tonumber(section.VirtualSize),
			raw = tonumber(section.PointerToRawData),
			rawSize = tonumber(section.SizeOfRawData),
			characteristics = tonumber(section.Characteristics),
		}
	end

	---@param rva integer
	local function sectionFor(rva)
		for _, section in ipairs(sections) do
			const size = section.vsize > section.rawSize and section.vsize or section.rawSize
			if rva >= section.va and rva < section.va + size then return section end
		end
		return nil
	end

	---@param rva integer
	local function fileOffsetOf(rva)
		const section = sectionFor(rva)
		if not section then return nil end
		const offset = section.raw + (rva - section.va)
		if offset < 0 or offset >= length then return nil end
		return offset
	end

	const dataDirectory = optional.DataDirectory[PE_EXPORT_DIR_INDEX]
	const exportRva = tonumber(dataDirectory.VirtualAddress)
	const exportSize = tonumber(dataDirectory.Size)
	if exportRva == 0 then return {} end

	const directoryOffset = fileOffsetOf(exportRva)
	if not directoryOffset or directoryOffset + ffi.sizeof("lde_dylib_pe_export_dir") > length then
		return nil, "PE export directory is not mapped"
	end
	const directory = ffi.cast(peExportDirPtr, raw + directoryOffset)

	const nameCount = tonumber(directory.NumberOfNames)
	if nameCount == 0 then return {} end
	const functionsOffset = fileOffsetOf(tonumber(directory.AddressOfFunctions))
	const namesOffset = fileOffsetOf(tonumber(directory.AddressOfNames))
	const ordinalsOffset = fileOffsetOf(tonumber(directory.AddressOfNameOrdinals))
	if not functionsOffset or not namesOffset or not ordinalsOffset then
		return nil, "PE export tables are not mapped"
	end
	if namesOffset + nameCount * 4 > length then
		return nil, "PE export name table out of bounds"
	end
	if ordinalsOffset + nameCount * 2 > length then
		return nil, "PE export ordinal table out of bounds"
	end

	---@type { [string]: "func" | "data" }
	const exports = {}
	for i = 0, nameCount - 1 do
		const nameRva = tonumber(ffi.cast(u32Ptr, raw + namesOffset + i * 4).value)
		const ordinal = tonumber(ffi.cast(u16Ptr, raw + ordinalsOffset + i * 2).value)
		const functionAt = functionsOffset + ordinal * 4
		if functionAt + 4 > length then return nil, "PE export function table out of bounds" end
		const functionRva = tonumber(ffi.cast(u32Ptr, raw + functionAt).value)
		-- A forwarder names another module in its RVA slot; it is not code here.
		if functionRva ~= 0
			and not (functionRva >= exportRva and functionRva < exportRva + exportSize) then
			const nameOffset = fileOffsetOf(nameRva)
			const section = sectionFor(functionRva)
			if nameOffset and section then
				const name = readCString(data, raw, nameOffset, length - nameOffset)
				if name and name ~= "" then
					exports[name] = bit.band(section.characteristics, IMAGE_SCN_MEM_EXECUTE) ~= 0
						and "func" or "data"
				end
			end
		end
	end
	return exports
end

---@param data string
---@param raw ffi.cdata*
---@param length integer
---@return { [string]: "func" | "data" }?
---@return string? err
local function parseMachO(data, raw, length)
	if length < MACHO_HEADER64_SIZE then return nil, "truncated Mach-O header" end
	const header = ffi.cast(machoHeaderPtr, raw)
	if header.magic ~= MACHO_MAGIC_64 then return nil, "not a thin 64-bit Mach-O image" end

	const commandCount = tonumber(header.ncmds)
	local at = MACHO_HEADER64_SIZE
	---@type integer[] # section flags, indexed by the 1-based n_sect
	const sections = {}
	---@class lde.dylib.MachoSymtab
	---@field symoff integer
	---@field nsyms integer
	---@field stroff integer
	---@field strsize integer
	---@type lde.dylib.MachoSymtab?
	local symtab = nil

	for _ = 1, commandCount do
		if at + ffi.sizeof("lde_dylib_macho_load_command") > length then
			return nil, "Mach-O load command out of bounds"
		end
		const command = ffi.cast(machoCommandPtr, raw + at)
		const kind = bit.band(tonumber(command.cmd), 0x7fffffff)
		const size = tonumber(command.cmdsize)
		if size < ffi.sizeof("lde_dylib_macho_load_command") or at + size > length then
			return nil, "invalid Mach-O load command size"
		end

		if kind == LC_SEGMENT_64 then
			if size < MACHO_SEGMENT64_SIZE then return nil, "truncated LC_SEGMENT_64" end
			const segment = ffi.cast(machoSegmentPtr, raw + at)
			const sectionCount = tonumber(segment.nsects)
			const sectionStart = at + MACHO_SEGMENT64_SIZE
			if sectionStart + sectionCount * MACHO_SECTION64_SIZE > at + size then
				return nil, "Mach-O sections out of bounds"
			end
			for i = 0, sectionCount - 1 do
				const section = ffi.cast(machoSectionPtr, raw + sectionStart + i * MACHO_SECTION64_SIZE)
				sections[#sections + 1] = tonumber(section.flags)
			end
		elseif kind == LC_SYMTAB then
			if size < ffi.sizeof("lde_dylib_macho_symtab_command") then
				return nil, "truncated LC_SYMTAB"
			end
			const commandData = ffi.cast(machoSymtabPtr, raw + at)
			symtab = {
				symoff = tonumber(commandData.symoff),
				nsyms = tonumber(commandData.nsyms),
				stroff = tonumber(commandData.stroff),
				strsize = tonumber(commandData.strsize),
			}
		end
		at = at + size
	end

	if not symtab then return {} end
	if symtab.stroff + symtab.strsize > length then return nil, "Mach-O string table out of bounds" end
	if symtab.symoff + symtab.nsyms * MACHO_NLIST64_SIZE > length then
		return nil, "Mach-O symbol table out of bounds"
	end

	---@type { [string]: "func" | "data" }
	const exports = {}
	for i = 0, symtab.nsyms - 1 do
		const entry = ffi.cast(machoNlistPtr, raw + symtab.symoff + i * MACHO_NLIST64_SIZE)
		const symbolType = tonumber(entry.n_type)
		if bit.band(symbolType, N_STAB) == 0
			and bit.band(symbolType, N_EXT) ~= 0
			and bit.band(symbolType, N_PEXT) == 0
			and bit.band(symbolType, N_TYPE) == N_SECT then
			const nameOffset = tonumber(entry.n_strx)
			if nameOffset < symtab.strsize then
				local name = readCString(data, raw, symtab.stroff + nameOffset,
					symtab.strsize - nameOffset)
				if name and name ~= "" then
					name = name:gsub("^_", "")
					const flags = sections[entry.n_sect]
					if name ~= "" and flags then
						const isText = bit.band(flags, S_ATTR_PURE_INSTRUCTIONS) ~= 0
							or bit.band(flags, S_ATTR_SOME_INSTRUCTIONS) ~= 0
						exports[name] = isText and "func" or "data"
					end
				end
			end
		end
	end
	return exports
end

const dylibExports = {}

--- Every symbol a native shared library exports, with its kind.
---@param path string
---@return { [string]: "func" | "data" }?
---@return string? err
function dylibExports.exports(path)
	const data = fs.read(path)
	if not data then return nil, "could not read " .. path end
	const length = #data
	if length < 4 then return nil, "file is too small: " .. path end

	if sea.isWasm(data) then
		const symbols, err = sea.readWasmSymbols(data)
		if not symbols then return nil, err end ---@cast symbols -nil
		---@type table<string, "func"|"data">
		const kinds = {}
		for name, signature in pairs(symbols) do kinds[name] = signature == "data" and "data" or "func" end
		return kinds
	end

	const raw = ffi.cast(u8Ptr, data)
	const magic = tonumber(ffi.cast(u32Ptr, raw).value)

	local result, err
	if magic == ELF_MAGIC then
		result, err = parseElf(data, raw, length)
	elseif magic == MACHO_MAGIC_64 then
		result, err = parseMachO(data, raw, length)
	elseif bit.band(magic, 0xffff) == PE_MAGIC then
		result, err = parsePe(data, raw, length)
	else
		return nil, "unrecognized native file format: " .. path
	end

	if result then
		-- The parsers read straight out of `data`; touch it after parsing so the
		-- GC cannot collect the string while a struct pointer still refers to it.
		if #data ~= length then return nil, "file changed while parsing: " .. path end
		return result
	end
	return nil, err
end

return dylibExports
