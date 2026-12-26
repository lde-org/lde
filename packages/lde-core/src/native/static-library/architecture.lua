--- For which processor an object file was compiled.

--- The numbers in ELF, Mach-O and COFF files.
const ELF = {
	[3] = "x86", [20] = "ppc", [21] = "ppc64", [40] = "arm", [62] = "x86_64", [183] = "aarch64", [243] = "riscv",
} ---@type table<integer, string>
const MACHO = {
	[7] = "x86", [12] = "arm", [18] = "ppc", [0x01000007] = "x86_64", [0x0100000C] = "aarch64", [0x01000012] = "ppc64",
	[0x0200000C] = "arm64_32",
} ---@type table<integer, string>
const COFF = {
	[0x14c] = "x86", [0x1c0] = "arm", [0x1c4] = "arm", [0x8664] = "x86_64", [0xaa64] = "aarch64", [0x200] = "ia64",
} ---@type table<integer, string>

--- Where the number of the processor is in a Mach-O file, by how the file starts: for one processor or for several,
--- with both byte orders.
---@type table<string, { at: integer, isBigEndian: boolean }>
const MACHO_STARTS = {
	["\xce\xfa\xed\xfe"] = { at = 5, isBigEndian = false },
	["\xcf\xfa\xed\xfe"] = { at = 5, isBigEndian = false },
	["\xfe\xed\xfa\xce"] = { at = 5, isBigEndian = true },
	["\xfe\xed\xfa\xcf"] = { at = 5, isBigEndian = true },
	["\xca\xfe\xba\xbe"] = { at = 9, isBigEndian = true },
	["\xca\xfe\xba\xbf"] = { at = 9, isBigEndian = true },
	["\xbe\xba\xfe\xca"] = { at = 9, isBigEndian = false },
}

const ALIASES = { ["x86-64"] = "x86_64", amd64 = "x86_64", arm64 = "aarch64" } ---@type table<string, string>

---@param bytes string
---@param at integer
---@param size integer
---@param isBigEndian boolean
---@return integer?
local function readInteger(bytes, at, size, isBigEndian)
	if #bytes < at + size - 1 then return nil end
	local number = 0
	for index = 0, size - 1 do
		number = number * 256 + bytes:byte(isBigEndian and at + index or at + size - 1 - index)
	end
	return number
end

const architecture = {}

--- Targets, ELF files and the rest have different names for the same processor.
---@param name string
---@return string
function architecture.normalize(name)
	return ALIASES[name] or name
end

---@param file string
---@return string? # nil if the file does not say it, as an archive does not.
function architecture.read(file)
	const handle = io.open(file, "rb")
	if not handle then return nil end
	const header = handle:read(20) or ""
	handle:close()

	if header:sub(1, 4) == "\127ELF" then
		const machine = readInteger(header, 19, 2, header:byte(6) == 2)
		return machine and (ELF[machine] or "ELF machine " .. machine)
	end
	const macho = MACHO_STARTS[header:sub(1, 4)]
	if macho then
		const processor = readInteger(header, macho.at, 4, macho.isBigEndian)
		return processor and (MACHO[processor] or "Mach-O cputype " .. processor)
	end
	const machine = readInteger(header, 1, 2, false)
	return machine and COFF[machine]
end

return architecture
