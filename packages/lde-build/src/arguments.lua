--- Tells what the arguments of a C compiler are for, so that a library which was asked for in one go can be compiled
--- and linked separately.
const path = require("path")

const arguments = {}

---@alias lde.build.Purpose "both" | "compile" | "link"

--- Flags whose value is the next argument.
const PAIRS = { ---@type table<string, lde.build.Purpose>
	["-target"] = "both", ["-arch"] = "both", ["-isysroot"] = "both", ["--sysroot"] = "both", ["-F"] = "both",
	["-I"] = "compile", ["-D"] = "compile", ["-U"] = "compile", ["-x"] = "compile", ["-include"] = "compile",
	["-isystem"] = "compile", ["-iquote"] = "compile", ["-idirafter"] = "compile", ["-iframework"] = "compile",
	["-Xclang"] = "compile", ["-MF"] = "compile", ["-MT"] = "compile", ["-MQ"] = "compile",
	["-framework"] = "link", ["-weak_framework"] = "link", ["-undefined"] = "link", ["-install_name"] = "link",
	["-Xlinker"] = "link", ["-T"] = "link", ["-u"] = "link", ["-z"] = "link", ["-e"] = "link", ["-L"] = "link",
	["-l"] = "link",
}

--- What flags with their value in the same argument begin with. All others are for both.
const PREFIXES = { ---@type { prefix: string, purpose: lde.build.Purpose }[]
	{ prefix = "-Wl,", purpose = "link" },
	{ prefix = "-l", purpose = "link" },
	{ prefix = "-L", purpose = "link" },
	-- With -Werror the linker would complain about warnings it does not know.
	{ prefix = "-W", purpose = "compile" },
	{ prefix = "-I", purpose = "compile" },
	{ prefix = "-D", purpose = "compile" },
	{ prefix = "-U", purpose = "compile" },
	{ prefix = "-M", purpose = "compile" },
	{ prefix = "-std=", purpose = "compile" },
	{ prefix = "-x", purpose = "compile" },
	{ prefix = "-shared", purpose = "link" },
	{ prefix = "-dynamiclib", purpose = "link" },
	{ prefix = "-static-lib", purpose = "link" },
	{ prefix = "-fuse-ld=", purpose = "link" },
}

--- What files are, by the end of their name in lower case.
const FILES = { ---@type table<string, "source" | "object" | "archive">
	c = "source", cc = "source", cpp = "source", cxx = "source", s = "source", m = "source", mm = "source",
	o = "object", obj = "object",
	a = "archive", lib = "archive",
}

---@class lde.build.Arguments
---@field output string?
---@field isLibrary boolean # Whether a shared library is asked for.
---@field isObjectOnly boolean # Whether nothing is linked.
---@field compile string[] # Flags to compile a source with.
---@field link string[] # Everything the linker needs, sources included.
---@field sources string[]
---@field sourcePlaces integer[] # Where they are in `link`.
---@field objects string[]
---@field archives string[]
---@field libraries string[] # Flags which name libraries, as the link of a whole program needs them.

---@param flag string
---@return lde.build.Purpose
local function getPurpose(flag)
	for _, entry in ipairs(PREFIXES) do
		if flag:sub(1, #entry.prefix) == entry.prefix then return entry.purpose end
	end
	return "both"
end

---@param sorted lde.build.Arguments
---@param flag string
---@param value string? # If it is an argument of its own.
local function addFlag(sorted, flag, value)
	const purpose = value and PAIRS[flag] or getPurpose(flag)
	for name, list in pairs({ compile = sorted.compile, link = sorted.link }) do
		if purpose == "both" or purpose == name then
			list[#list + 1] = flag
			list[#list + 1] = value
		end
	end

	const libraries = sorted.libraries
	if flag == "-framework" or flag == "-weak_framework" then
		-- One argument, as the two would not stay together.
		libraries[#libraries + 1] = "-Wl," .. flag .. "," .. (value or "")
	elseif flag:find("^%-[lL]") or flag:find("^%-Wl,%-framework,") or flag:find("^%-Wl,%-weak_framework,") then
		libraries[#libraries + 1] = flag .. (value or "")
	end
end

---@param sorted lde.build.Arguments
---@param file string
local function addFile(sorted, file)
	sorted.link[#sorted.link + 1] = file
	const kind = FILES[path.extension(file):lower()]
	if kind == "source" then
		sorted.sources[#sorted.sources + 1] = file
		sorted.sourcePlaces[#sorted.sources] = #sorted.link
	elseif kind == "object" then
		sorted.objects[#sorted.objects + 1] = file
	elseif kind == "archive" then
		sorted.archives[#sorted.archives + 1] = file
	end
end

---@param args string[]
---@return lde.build.Arguments
function arguments.sort(args)
	---@type lde.build.Arguments
	const sorted = {
		isLibrary = false, isObjectOnly = false, compile = {}, link = {}, sources = {}, sourcePlaces = {}, objects = {}, archives = {},
		libraries = {},
	}
	local index = 1
	while index <= #args do
		const arg = args[index] or ""
		if arg == "-o" then
			sorted.output = args[index + 1]
			index += 1
		elseif arg == "-c" then
			sorted.isObjectOnly = true
		elseif PAIRS[arg] then
			addFlag(sorted, arg, args[index + 1])
			index += 1
		elseif arg:sub(1, 1) == "-" then
			if arg == "-shared" or arg == "-dynamiclib" then sorted.isLibrary = true end
			addFlag(sorted, arg)
		else
			addFile(sorted, arg)
		end
		index += 1
	end
	if sorted.isObjectOnly then sorted.isLibrary = false end
	return sorted
end

--- Whether an argument may be a file which is read, and not a value or the output.
---@param args string[]
---@param index integer
---@return boolean
function arguments.isInput(args, index)
	const before = args[index - 1] or ""
	if before == "-o" or before == "-D" or before == "-U" or before == "-I" then return false end
	return true
end

---@param args string[]
---@return boolean
function arguments.hasCSource(args)
	for _, arg in ipairs(args) do
		const extension = path.extension(arg)
		if arg:sub(1, 1) ~= "-" and FILES[extension:lower()] == "source" and extension:lower():sub(1, 1) == "c" then
			return true
		end
	end
	return false
end

return arguments
