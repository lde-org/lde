-- Native extension discovery shared by bundle, bloat, and compile: which
-- suffixes a platform loads and how a file below the module dir maps to a
-- module name and to a bundle cpath key.

const fs = require("fs")
const path = require("path")

const features = require("lde-core.package.features")

const nativeext = {}

---@param platform string # sea target platform name
function nativeext.extsFor(platform)
	if platform == "windows" then return { "dll" } end
	if platform == "macos" or platform == "ios" or platform == "ios-simulator" then return { "so", "dylib" } end
	return { "so" }
end

--- The running host's platform, spelled like a sea target platform.
function nativeext.hostPlatform()
	if jit.os == "Windows" then return "windows" end
	if jit.os == "OSX" then return "macos" end
	return jit.os:lower()
end

---@class lde.nativeext.File
---@field name string # dotted module name, as compile.lua names it
---@field ext string
---@field path string # absolute path
---@field cpath string # key inside the bundle's extracted native dir

--- Walks a package's module dir for native libraries, skipping the same
--- entries a bundle skips: the top-level `tests` dir unless the package is
--- named tests, dot entries (lde's markers and build scripts' caches), CMake
--- build trees (a build script's intermediates, e.g. curl/build/lib/libcurl.dll,
--- next to the library it actually installed), and paths a feature flag excludes.
---@param modulesDir string
---@param opts { exts: string[], rootName: string, excludesFor: fun(alias: string): string[]? }
function nativeext.scan(modulesDir, opts)
	---@param fileName string
	local function matchExt(fileName)
		for _, ext in ipairs(opts.exts) do
			if fileName:match("%." .. ext .. "$") then
				return ext
			end
		end
		return nil
	end

	---@type lde.nativeext.File[]
	local files = {}

	for entry in fs.readdir(modulesDir) do
		if entry.name == "tests" and opts.rootName ~= "tests" then
			-- A package *named* tests owns its module dir there; every other package's tests must never reach a bundle.
			goto continue
		end
		if entry.name:sub(1, 1) == "." then
			-- A build cache keeps a library per target side by side; only what the build installed as a module ships.
			goto continue
		end

		local entryPath = path.join(modulesDir, entry.name)
		if fs.isdir(entryPath) then
			local excludes = opts.excludesFor(entry.name)
			---@type table<string, boolean>
			local isBuildTree = {}
			---@param relativeDir string
			local function inBuildTree(relativeDir)
				if relativeDir == "." or relativeDir == "" then return false end
				local cached = isBuildTree[relativeDir]
				if cached == nil then
					cached = fs.exists(path.join(entryPath, relativeDir, "CMakeCache.txt"))
						or inBuildTree(path.dirname(relativeDir))
					isBuildTree[relativeDir] = cached
				end
				return cached
			end
			for relativePath in fs.scan(entryPath, "**") do
				local ext = matchExt(relativePath)
				if ext and not features.isExcluded(relativePath, excludes) and not inBuildTree(path.dirname(relativePath)) then
					const relativeName = relativePath:gsub("%." .. ext .. "$", ""):gsub(path.separator, "/")
					local name, cpath
					if relativeName == "" then
						name = entry.name
						cpath = entry.name:gsub("%.", "/") .. "." .. ext
					else
						name = entry.name .. "." .. relativeName:gsub("/", ".")
						cpath = (entry.name .. "." .. relativeName):gsub("%.", "/") .. "." .. ext
					end
					files[#files + 1] = {
						name = name,
						ext = ext,
						path = path.join(entryPath, relativePath),
						cpath = cpath,
					}
				end
			end
		else
			local ext = matchExt(entry.name)
			if ext then
				local name = entry.name:gsub("%." .. ext .. "$", "")
				if not features.isExcluded(entry.name, opts.excludesFor(name)) then
					files[#files + 1] = {
						name = name,
						ext = ext,
						path = entryPath,
						cpath = entry.name,
					}
				end
			end
		end

		::continue::
	end

	return files
end

return nativeext
