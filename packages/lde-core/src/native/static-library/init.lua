--- Finds the object files of the native libraries of a package, so that `lde compile` can link them into the
--- executable. A library without them is copied into it as it is, and unpacked when the program starts.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const target = require("lde-core.base.target")
const builder = require("lde-core.native.builder")
const libraryExports = require("lde-core.native.library-exports")
const architecture = require("lde-core.native.static-library.architecture")
const Conflicts = require("lde-core.native.static-library.conflicts")
const readCMake = require("lde-core.native.static-library.cmake")
const isolate = require("lde-core.native.static-library.isolate")
const metadata = require("lde-core.native.static-library.metadata")
const toolchain = require("lde-core.native.toolchain")

---@class lde.staticlib.Symbol
---@field name string
---@field kind "func" | "data"

---@class lde.staticlib.Artifact
---@field name string # As it is required.
---@field path string # The shared library.
---@field symbols lde.staticlib.Symbol[] # Sorted by name.
---@field module string? # The `luaopen_*` function, if it is a module for Lua.

---@class lde.staticlib.Collected
---@field objects string[]
---@field libs string[]
---@field artifacts lde.staticlib.Artifact[]
---@field shared sea.Library[] # Those that cannot be linked.
---@field fellBack { name: string, reason: string }[] # Why not.

--- LuaJIT's functions for shared libraries. An executable has the real ones, and cannot have both.
const STUB = "liblde_stub.a"

const staticlib = {
	META_DIR = metadata.DIR,
	writeMeta = metadata.write,
}

---@return string
local function getWantedArchitecture()
	const wanted = target.get() or assert(builder.get():getHostTarget(toolchain.getCCBin()))
	return architecture.normalize(wanted.arch)
end

---@param dir string
---@param objects string[]
---@param wanted string # Architecture
---@return string[]? # With absolute paths.
---@return string? err
local function checkObjects(dir, objects, wanted)
	const checked = {} ---@type string[]
	for index, object in ipairs(objects) do
		const file = path.isAbsolute(object) and object or path.join(dir, object)
		if not fs.exists(file) then return nil, "object file is missing: " .. file end
		const actual = architecture.read(file)
		if actual and actual ~= wanted then return nil, "objects were built for " .. actual .. ", not " .. wanted end
		checked[index] = file
	end
	return checked
end

--- What to link instead of a shared library, and what it exports.
---@param file string
---@param wanted string # Architecture
---@return lde.staticlib.Info?
---@return lde.library.Exports
---@return string? err # Why there is nothing to link.
local function readLibrary(file, wanted)
	const dir, name = path.dirname(file), path.basename(file)
	const info = metadata.read(dir, name) or readCMake(dir, name)
	if not info then return nil, {}, "no object files are available for " .. file .. "; compile it with build:cc" end
	if #info.objects == 0 then return nil, {}, "no objects" end
	const objects, objectsError = checkObjects(dir, info.objects, wanted)
	if not objects then return nil, {}, objectsError end
	const exports, exportsError = libraryExports.exports(file)
	if not exports then return nil, {}, "cannot read exports of " .. file .. ": " .. (exportsError or "unknown error") end
	return { objects = objects, libs = info.libs }, exports
end

--- Lua leaves out what is before a hyphen: "lua-utf8" has luaopen_utf8.
---@param module string
---@param exports lde.library.Exports
---@return string?
local function findOpener(module, exports)
	for _, name in ipairs({ module:gsub("^[^-]*%-", "", 1), module }) do
		const opener = "luaopen_" .. tostring(name):gsub("[%.-]", "_")
		if exports[opener] then return opener end
	end
	return nil
end

---@param file lde.nativeext.File
---@param exports lde.library.Exports
---@return lde.staticlib.Artifact
local function describe(file, exports)
	const symbols = {} ---@type lde.staticlib.Symbol[]
	for name, kind in pairs(exports) do symbols[#symbols + 1] = { name = name, kind = kind } end
	table.sort(symbols, |a, b| -> a.name < b.name)
	return { name = file.name, path = file.path, symbols = symbols, module = findOpener(file.name, exports) }
end

---@param list string[]
---@param isListed table<string, boolean>
---@param values string[]
local function addMissing(list, isListed, values)
	for _, value in ipairs(values) do
		if not isListed[value] then
			isListed[value] = true
			list[#list + 1] = value
		end
	end
end

--- iOS and browsers load no code while a program runs, so there a library that cannot be linked is of no use.
---@return boolean
local function needsAllLinked()
	const wanted = target.get()
	return wanted ~= nil and (wanted.ios ~= nil and wanted.ios ~= false or wanted.kind == "web")
end

---@param package lde.Package
---@param collected lde.staticlib.Collected
local function requireAllLinked(package, collected)
	const wanted = target.get()
	if not wanted or not needsAllLinked() or #collected.fellBack == 0 then return end
	const details = {} ---@type string[]
	for index, library in ipairs(collected.fellBack) do
		details[index] = "'" .. library.name .. "' (" .. library.reason .. ")"
	end
	errors.raise("Cannot build '" .. package:getName() .. "' for " .. wanted.name
		.. ": " .. (wanted.ios and "iOS forbids loading code" or "a web app cannot load native code")
		.. " at run time, so every native library must be statically linked, "
		.. "but no linkable objects were found for " .. table.concat(details, ", "))
end

---@param package lde.Package
---@param files lde.nativeext.File[]
---@return lde.staticlib.Collected
function staticlib.collect(package, files)
	const collected = { objects = {}, libs = {}, artifacts = {}, shared = {}, fellBack = {} } ---@type lde.staticlib.Collected
	const isListed = {} ---@type table<string, boolean>
	const conflicts = Conflicts.new()
	const wanted = #files > 0 and getWantedArchitecture() or ""

	for _, file in ipairs(files) do
		local info, exports, err = readLibrary(file.path, wanted)
		local objects ---@type string[]?
		if info then
			objects, err = conflicts:add(file.name, info.objects)
			const opener = findOpener(file.name, exports)
			const alone = not objects and opener and isolate(file.path, info.objects, opener)
			if alone and opener then
				-- It may still ask for the file it is in.
				objects, err = conflicts:add(file.name, { alone })
				exports = { [opener] = "func" } --[[@as lde.library.Exports]]
			end
		end
		if info and objects then
			addMissing(collected.objects, isListed, objects)
			for _, lib in ipairs(info.libs) do
				if path.basename(lib) ~= STUB then addMissing(collected.libs, isListed, { lib }) end
			end
			collected.artifacts[#collected.artifacts + 1] = describe(file, exports)
		else
			-- It is taken along as it is, and could never be loaded.
			const actual = architecture.read(file.path)
			if actual and actual ~= wanted and not needsAllLinked() then
				errors.raise(("The library '%s' was built for %s, not %s"):format(file.name, actual, wanted), { hint = "It is at " .. file.path })
			end
			collected.shared[#collected.shared + 1] = { name = file.name, path = file.path }
			collected.fellBack[#collected.fellBack + 1] = { name = file.name, reason = err or "" }
		end
	end

	requireAllLinked(package, collected)
	return collected
end

return staticlib
