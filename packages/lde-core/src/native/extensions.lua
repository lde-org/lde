--- Finds the native libraries among the modules of a package.
const fs = require("fs")
const path = require("path")

const features = require("lde-core.package.features")

---@class lde.nativeext.File
---@field name string # As it is required: "foo.bar".
---@field ext string
---@field path string
---@field cpath string # Where it goes in a bundle: "foo/bar.so".

---@class lde.nativeext.ScanOptions
---@field exts string[]
---@field rootName string # Of the package.
---@field isShipped fun(file: string): boolean # By its place among the modules.
---@field excludesFor fun(alias: string): string[]? # Modules which feature flags leave out.

const nativeext = {}

---@param platform string # As `sea` names it.
---@return string[]
function nativeext.extsFor(platform)
	if platform == "windows" then return { "dll" } end
	if platform == "macos" or platform == "ios" or platform == "ios-simulator" then return { "so", "dylib" } end
	return { "so" }
end

--- This machine, as `sea` names it.
---@return string
function nativeext.hostPlatform()
	return jit.os == "OSX" and "macos" or jit.os:lower()
end

---@param fileName string
---@param exts string[]
---@return string?
local function matchExtension(fileName, exts)
	for _, ext in ipairs(exts) do
		if fileName:sub(-#ext - 1) == "." .. ext then return ext end
	end
	return nil
end

--- Whether a directory belongs to a build of CMake. What it made there was installed elsewhere, too.
---@param root string
---@param dir string # Below `root`.
---@param known table<string, boolean>
---@return boolean
local function isBuildTree(root, dir, known)
	if dir == "." or dir == "" then return false end
	if known[dir] == nil then
		known[dir] = fs.exists(path.join(root, dir, "CMakeCache.txt")) or isBuildTree(root, path.dirname(dir), known)
	end
	return known[dir]
end

---@param files lde.nativeext.File[]
---@param dir string
---@param alias string # Of the package that the directory is.
---@param options lde.nativeext.ScanOptions
local function scanPackage(files, dir, alias, options)
	const excludes = options.excludesFor(alias)
	const known = {} ---@type table<string, boolean>
	for file in fs.scan(dir, "**") do
		const ext = matchExtension(file, options.exts)
		if ext and options.isShipped(path.join(alias, file)) and not features.isExcluded(file, excludes) and not isBuildTree(dir, path.dirname(file), known) then
			const name = alias .. "." .. file:sub(1, -#ext - 2):gsub(path.separator, ".")
			files[#files + 1] = {
				name = name, ext = ext, path = path.join(dir, file), cpath = name:gsub("%.", "/") .. "." .. ext,
			}
		end
	end
end

---@param modulesDir string
---@param options lde.nativeext.ScanOptions
---@return lde.nativeext.File[]
function nativeext.scan(modulesDir, options)
	const files = {} ---@type lde.nativeext.File[]
	for entry in fs.readdir(modulesDir) or function() end do
		const name, file = entry.name, path.join(modulesDir, entry.name)
		-- Tests are no part of a program. Names with a dot are caches of builds, and marks of lde.
		if name:sub(1, 1) == "." or name == "tests" and options.rootName ~= "tests" then continue end
		if fs.isdir(file) then
			scanPackage(files, file, name, options)
			continue
		end
		const ext = matchExtension(name, options.exts)
		const module = ext and name:sub(1, -#ext - 2)
		if ext and module and options.isShipped(name) and not features.isExcluded(name, options.excludesFor(module)) then
			files[#files + 1] = { name = module, ext = ext, path = file, cpath = name }
		end
	end
	return files
end

return nativeext
