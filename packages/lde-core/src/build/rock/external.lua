--- Finds what a rock needs and no rock brings: the libraries, headers and programs of its `external_dependencies`.
--- For each of them there are the variables NAME_DIR, NAME_BINDIR, NAME_INCDIR and NAME_LIBDIR, as with LuaRocks.
const env = require("env")
const fs = require("fs")
const path = require("path")

const apple = require("lde-core.native.apple")

const external = {}

---@class lde.build.External
---@field library (string|string[])?
---@field header (string|string[])?
---@field program (string|string[])?

---@alias lde.build.ExternalKind "library" | "header" | "program"

--- Where to look for something.
---@class lde.build.ExternalCheck
---@field kind lde.build.ExternalKind
---@field folders string[]
---@field files string[]
---@field allowsVersions boolean? # "libxml2.so.2" is enough to load a library while a program runs.

const PREFIXES = { ---@type table<string, string[]>
	Windows = { "c:/external", "c:/mingw", "c:/windows/system32" },
	OSX = { "/opt/homebrew", "/usr/local", "/usr", "" },
}
const OTHER_PREFIXES = { "/usr/local", "/usr", "" }

--- Without a version: a program cannot be linked with "libyaml-0.so.2". See `allowsVersions`.
const LIBRARY_FILES = { ---@type table<string, string[]>
	Windows = { "lib%s.dll.a", "%s.dll.a", "lib%s.a", "cyg%s.dll", "lib%s.dll", "%s.dll", "%s.lib" },
	OSX = { "lib%s.a", "lib%s.so", "lib%s.dylib", "lib%s.tbd" },
}
const OTHER_LIBRARY_FILES = { "lib%s.a", "lib%s.so" }

---@param name string # Of the dependency.
---@return string[]
local function getPrefixes(name)
	const chosen = env.var(name .. "_DIR")
	if chosen then return { (chosen:gsub("/+$", "")) } end
	const prefixes = { unpack(PREFIXES[jit.os] or OTHER_PREFIXES) } ---@type string[]
	-- What macOS itself has, like zlib and expat, has its headers only there.
	const sdk = apple.getSdk()
	prefixes[#prefixes + 1] = sdk and path.join(sdk, "usr") or nil
	return prefixes
end

--- A rockspec may also write "libfoo.so", or only the end of a name that has a version in it.
---@param name string
---@return string
local function getStem(name)
	return (name:gsub("^lib(.+)%.%a+$", "%1"))
end

---@param names string|string[]
---@param patterns string[]
---@return string[]
local function getFiles(names, patterns)
	const files = {} ---@type string[]
	for _, name in ipairs(type(names) == "string" and { names } or names --[[@as string[] ]]) do
		const isLibrary = patterns[1] ~= "%s"
		for _, pattern in ipairs(patterns) do files[#files + 1] = pattern:format(isLibrary and getStem(name) or name) end
		if isLibrary and name:find(".", 1, true) then files[#files + 1] = name end
	end
	return files
end

--- Fedora has lib64, Debian something like lib/x86_64-linux-gnu.
---@param prefix string
---@return string[]
local function getLibraryFolders(prefix)
	if jit.os == "OSX" then return { "lib" } end
	const folders = { "lib64", "lib" }
	const entries = jit.os ~= "Windows" and fs.readdir(path.join(prefix, "lib"))
	if not entries then return folders end
	for entry in entries do
		if entry.type == "dir" and entry.name:find("%-linux%-gnu$") then
			folders[#folders + 1] = path.join("lib", entry.name)
		end
	end
	return folders
end

---@param wanted lde.build.External
---@param prefix string
---@param isCompiled boolean
---@return lde.build.ExternalCheck[]
local function getChecks(wanted, prefix, isCompiled)
	const checks = {} ---@type lde.build.ExternalCheck[]
	if wanted.library then
		const files = getFiles(wanted.library, LIBRARY_FILES[jit.os] or OTHER_LIBRARY_FILES)
		checks[#checks + 1] = { kind = "library", folders = getLibraryFolders(prefix), files = files, allowsVersions = not isCompiled }
	end
	if wanted.header then
		checks[#checks + 1] = { kind = "header", folders = { "include" }, files = getFiles(wanted.header, { "%s" }) }
	end
	if wanted.program then
		const files = getFiles(wanted.program, { jit.os == "Windows" and "%s.exe" or "%s" })
		checks[#checks + 1] = { kind = "program", folders = { "bin" }, files = files }
	end
	return checks
end

---@param dir string
---@param file string
---@return boolean
local function hasVersionOf(dir, file)
	if not file:find("%.so$") then return false end
	for entry in fs.readdir(dir) or || -> nil do
		if entry.name:sub(1, #file + 1) == file .. "." and fs.isfile(path.join(dir, entry.name)) then return true end
	end
	return false
end

---@param prefix string
---@param check lde.build.ExternalCheck
---@param tried string[] # Gets the files that do not exist.
---@return string? dir
local function findDir(prefix, check, tried)
	for _, folder in ipairs(check.folders) do
		for _, file in ipairs(check.files) do
			const place = path.join(prefix, folder, file)
			const dir = path.join(prefix, folder)
			if fs.isfile(place) or check.allowsVersions and hasVersionOf(dir, file) then return dir end
			tried[#tried + 1] = place
		end
	end
	return nil
end

const SUFFIXES = { library = "LIBDIR", header = "INCDIR", program = "BINDIR" } ---@type table<lde.build.ExternalKind, string>

--- The directories of one dependency, if everything it needs is below this prefix, or where the user says.
---@param name string
---@param prefix string
---@param wanted lde.build.External
---@param isCompiled boolean
---@param failure { kind: string?, tried: string[] }
---@return { DIR: string, BINDIR: string, INCDIR: string, LIBDIR: string }?
local function findBelow(name, prefix, wanted, isCompiled, failure)
	const dirs = {} ---@type table<lde.build.ExternalKind, string>
	for _, check in ipairs(getChecks(wanted, prefix, isCompiled)) do
		const chosen = env.var(name .. "_" .. (SUFFIXES[check.kind] or ""))
		if chosen then check.folders = { "" } end
		const dir = findDir(chosen or prefix, check, failure.tried)
		if not dir then
			failure.kind = failure.kind or check.kind
			return nil
		end
		dirs[check.kind] = dir
	end
	return {
		DIR = prefix,
		BINDIR = dirs.program or path.join(prefix, "bin"),
		INCDIR = dirs.header or path.join(prefix, "include"),
		LIBDIR = dirs.library or path.join(prefix, "lib"),
	}
end

--- Where the user says that they are, which may be anywhere.
---@param dependencies table<string, lde.build.External|string>
---@return string[]
function external.getChosenDirs(dependencies)
	const found = {} ---@type string[]
	for name in pairs(dependencies) do
		for _, suffix in ipairs({ "DIR", "LIBDIR", "INCDIR", "BINDIR" }) do found[#found + 1] = env.var(name .. "_" .. suffix) end
	end
	return found
end

--- Something missing is an error here, as a build tool which gets an empty variable fails in strange ways.
---@param dependencies table<string, lde.build.External|string>
---@param packageName string
---@param isCompiled boolean # Otherwise it only loads the libraries.
---@return table<string, string>? variables
---@return string? err
function external.find(dependencies, packageName, isCompiled)
	const variables = {} ---@type table<string, string>
	for name, entry in pairs(dependencies) do
		const wanted = type(entry) == "table" and entry or {} ---@cast wanted lde.build.External
		const failure = { tried = {} } ---@type { kind: string?, tried: string[] }
		local found
		for _, prefix in ipairs(getPrefixes(name)) do
			found = findBelow(name, prefix, wanted, isCompiled, failure)
			if found then break end
		end
		if not found then
			return nil, "Could not find " .. (failure.kind or "a") .. " file for " .. name .. " (tried "
				.. table.concat(failure.tried, ", ") .. "). " .. name .. " is an external dependency of '" .. packageName
				.. "'; install it on your system or set " .. name .. "_DIR=<prefix>, or " .. name .. "_INCDIR and " .. name .. "_LIBDIR, so lde can find an existing install."
		end
		for suffix, dir in pairs(found) do variables[name .. "_" .. suffix] = dir end
	end
	return variables
end

return external
