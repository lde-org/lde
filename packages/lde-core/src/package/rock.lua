--- What a rockspec says, in the words of lde: which modules there are, what to compile, what it depends on.
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")
const util = require("util")

const rocks = require("lde-core.fetch.rocks")
const Config = require("lde-core.package.config")
const addDependencies = require("lde-core.package.rock-dependencies")

const curl = util.lazy(|| -> require("curl-sys"))

---@class lde.Rock
---@field dir string
---@field text string # Of the rockspec.
---@field spec rocked.raw.Output
---@field buildType string
---@field modules table<string, string> # Name to Lua file.
---@field nativeModules table<string, lde.rockspec.NativeModuleSpec>
---@field binScripts table<any, string>
---@field installLuaFiles table<any, string>
---@field installLibFiles table<any, string>
---@field private binEntry string?
const Rock = {}
Rock.__index = Rock

--- LuaRocks accepts a plain string or a list for a native module's
--- sources/libraries/libdirs/incdirs/defines (lzlib uses `libraries = "z"`), and a
--- build-level default applies to every module unless the module overrides it.
---@class lde.rockspec.NativeModuleSpec
---@field sources string|string[]
---@field libraries string|string[]?
---@field libdirs string|string[]?
---@field incdirs string|string[]?
---@field defines string|string[]?

---@class lde.rockspec.NormalizedNativeModule
---@field sources string[]
---@field libraries string[]?
---@field libdirs string[]?
---@field incdirs string[]?
---@field defines string[]?

---@param src table # NativeModuleSpec or rocked.raw.NativeSource (same shape)
---@param buildTable table?
local function normalizeModule(src, buildTable)
	local sources = src.sources
	if type(sources) == "string" then
		src.sources = { sources }
	end
	for _, f in ipairs({ "libraries", "libdirs", "incdirs", "defines" }) do
		const value = src[f]
		if type(value) == "string" then
			src[f] = { value }
		elseif value == nil and buildTable then
			const fallback = buildTable[f]
			if fallback ~= nil then
				src[f] = type(fallback) == "string" and { fallback } or fallback
			end
		end
	end
	return src
end

--- LuaRocks' builtin backend autodetects modules when a rockspec (format 3.0+)
--- declares none: every .lua/.c file under the source root becomes a module named by
--- its path with a leading src/, lua/ or lib/ stripped. Used by rocks such as
--- luarocks-build-rust-mlua that ship their backend as a bare source tree.
---@param pkgDir string
---@param packageName string
---@return table<string, string> luaModules
---@return table<string, lde.rockspec.NativeModuleSpec> nativeModules
local function autodetectModules(pkgDir, packageName)
	local luaModules, nativeModules = {}, {}
	local base = pkgDir
	for _, prefix in ipairs({ "src", "lua", "lib" }) do
		if fs.isdir(path.join(pkgDir, prefix)) then
			base = path.join(pkgDir, prefix)
			break
		end
	end

	-- Stored module paths are relative to the package root.
	const basePrefix = base ~= pkgDir
		and (path.relative(pkgDir, base):gsub("\\", "/") .. "/")
		or ""

	for rel in fs.scan(base, "**") do
		const first = rel:match("^([^/\\]+)")
		if first == "target" or first == ".git" or first == "build.luarocks" or first == "install.lde" then
			goto continue
		end
		local ext = path.extension(rel)
		if ext == "lua" or ext == "c" then
			local modName = rel:gsub("\\", "/"):gsub("%." .. ext .. "$", ""):gsub("/", ".")
			modName = modName:gsub("%.init$", "")
			if modName == "" then modName = packageName end
			const srcPath = basePrefix .. rel
			const isInit = rel:match("[/\\]init%.lua$") or rel == "init.lua"
			-- x.lua wins over x/init.lua, mirroring require()'s search order.
			if ext == "lua" then
				if not luaModules[modName] or not isInit then
					luaModules[modName] = srcPath
				end
			else
				if not nativeModules[modName] or not isInit then
					nativeModules[modName] = { sources = { srcPath } }
				end
			end
		end
		::continue::
	end
	return luaModules, nativeModules
end

---@param dir string
---@return string?
function Rock.findSpec(dir)
	const entries = fs.isdir(dir) and fs.readdir(dir)
	if not entries then return nil end
	for entry in entries do
		if entry.type == "file" and entry.name:match("%.rockspec$") then return path.join(dir, entry.name) end
	end
	return nil
end

---@param dir string
---@param rockspecPath string? # File or URL. By default the one in the directory.
---@return lde.Rock?
---@return string? err
function Rock.open(dir, rockspecPath)
	local content
	if not rockspecPath then -- Search for a rockspec in the directory
		rockspecPath = Rock.findSpec(dir)
		if not rockspecPath then
			return nil, "No rockspec found in directory: " .. dir
		end

		content = fs.read(rockspecPath)
		if not content then
			return nil, "Could not read rockspec: " .. rockspecPath
		end
	elseif rockspecPath:match("^https?://") then -- Looks like a URL
		const cacheFile = rocks.rockspecCacheFile(rockspecPath)
		if fs.exists(cacheFile) then
			content = fs.read(cacheFile)
		else
			const res, err = curl().get(rockspecPath)
			if not res then
				return nil, "Could not fetch rockspec: " .. rockspecPath .. ": " .. (err or "")
			end

			content = res.body
			fs.write(cacheFile, content)
		end
	else -- Looks like a path
		if not path.isAbsolute(rockspecPath) then
			rockspecPath = path.join(dir, rockspecPath)
		end
		content = fs.read(rockspecPath)
		if not content then
			return nil, "Could not read rockspec: " .. rockspecPath
		end
	end ---@cast content -nil

	const ok, spec = rocked.parse(content)
	if not ok then
		return nil, "Failed to parse rockspec: " .. (spec or rockspecPath)
	end ---@cast spec rocked.raw.Output

	local modules = {}
	local nativeModules = {}
	const binScripts, installLuaFiles, installLibFiles = {}, {}, {}

	-- Only builtin/module builds interpret build.modules as module sources; other
	-- backends consume the table themselves (rust-mlua uses an array of crate
	-- names), so never warn about entries we don't understand.
	const buildType = spec.build?.type ?? "builtin"
	const interpretsModules = buildType == "builtin" or buildType == "module"

	if spec.build then
		for modname, src in pairs(spec.build.modules or {}) do
			if type(src) == "string" then
				if path.extension(src) == "lua" then
					modules[modname] = src
				elseif path.extension(src) == "c" then
					nativeModules[modname] = { sources = { src } }
								end
			elseif type(src) == "table" and src.sources then ---@cast src rocked.raw.NativeSource
				nativeModules[modname] = normalizeModule(src, spec.build)
			elseif type(src) == "table" and (src --[[@as table]])[1] then
				nativeModules[modname] = normalizeModule({ sources = src }, spec.build)
			end
		end

		const platFallbacks = {
			darwin = { "macosx", "unix" },
			linux  = { "linux", "unix" },
			win32  = { "win32", "mingw32", "windows" }
		}
		const jitPlatform = jit.os == "Windows" ? "win32" : jit.os == "OSX" ? "darwin" : "linux"

		local platBuild
		for _, key in ipairs(platFallbacks[jitPlatform] or { jitPlatform }) do
			platBuild = spec.build.platforms?.[key]
			if platBuild then break end
		end

		-- The command backend runs the commands in ctx.spec.build, so a platform
		-- override (e.g. a Windows-only install command) must land in the base
		-- build table.
		if platBuild then
			const platCommands = platBuild --[[@as { build_command: string?, install_command: string? }]]
			if platCommands.build_command then spec.build.build_command = platCommands.build_command end
			if platCommands.install_command then spec.build.install_command = platCommands.install_command end
		end

		-- No platform entry means the base build table applies as-is: a partial
		-- platforms table (yuescript's windows-only install override) is fine.
		const platformModules = platBuild?.modules ?? {} ---@cast platformModules table<string, rocked.raw.BuildSource>
		for modname, src in pairs(platformModules) do
			if type(src) == "string" then
				if path.extension(src) == "lua" then
					modules[modname] = src
				else
					nativeModules[modname] = { sources = { src } }
				end
			elseif type(src) == "table" and src.sources then
				nativeModules[modname] = normalizeModule(src, platBuild)
			end
		end

		-- Platform build tables (e.g. platforms.unix) merge over the base build;
		-- LuaSec declares its install.lua only there.
		if spec.build.install then
			for k, v in pairs(spec.build.install.bin or {}) do binScripts[k] = v end
			for k, v in pairs(spec.build.install.lua or {}) do installLuaFiles[k] = v end
			for k, v in pairs(spec.build.install.lib or {}) do installLibFiles[k] = v end
		end
		if platBuild and platBuild.install then
			for k, v in pairs(platBuild.install.bin or {}) do binScripts[k] = v end
			for k, v in pairs(platBuild.install.lua or {}) do installLuaFiles[k] = v end
			for k, v in pairs(platBuild.install.lib or {}) do installLibFiles[k] = v end
		end
	end

	local binEntry
	const bk, bv = next(binScripts)
	if bk then binEntry = type(bk) == "number" and path.basename(bv --[[@as string]]) or bk end

	-- LuaRocks' builtin backend autodetects modules when a rockspec (format 3.0+)
	-- declares none.
	if next(modules) == nil and next(nativeModules) == nil
		and (buildType == "builtin" or buildType == "module") then
		local autoLua, autoNative = autodetectModules(dir, spec.package or "")
		modules, nativeModules = autoLua, autoNative
	end

	return setmetatable({
		dir = dir,
		text = content,
		spec = spec,
		buildType = buildType,
		modules = modules,
		nativeModules = nativeModules,
		binScripts = binScripts,
		installLuaFiles = installLuaFiles,
		installLibFiles = installLibFiles,
		binEntry = binEntry,
	}, Rock)
end

--- Whether its modules are listed in the rockspec, so that no other build tool is needed.
---@return boolean
function Rock:isBuiltin()
	return self.buildType == "builtin" or self.buildType == "module" or self.buildType == "none"
end

--- Whether its build may use what its dependencies built.
---@return boolean
function Rock:hasBuildDependencies()
	return not self:isBuiltin() or next(self.nativeModules) ~= nil
end

--- Whether `name` is a module source rather than a runnable entry point.
---@param name string
function Rock.isModuleFile(name)
	return name:match("%.lua$") ~= nil
		or name:match("%.tl$") ~= nil
		or name:match("%.moon$") ~= nil
		or name:match("%.so$") ~= nil
		or name:match("%.dylib$") ~= nil
		or name:match("%.dll$") ~= nil
end

---@return lde.Package.Config
function Rock:readConfig()
	const spec, buildType, dir = self.spec, self.buildType, self.dir
	local deps = {}
	addDependencies(deps, spec.dependencies or {})
	-- Build backends (e.g. luarocks-build-rust-mlua) install alongside runtime
	-- deps so their modules resolve at build time.
	addDependencies(deps, spec.build_dependencies or {})

	local resolvedBin = self.binEntry
	if not resolvedBin and (buildType == "make" or buildType == "cmake") then
		-- make/cmake installs are promoted into the package target dir; take the
		-- first entry there that could be a program. A library's target dir
		-- holds files like lgi's class.lua / corelgilua51.so, and picking one of
		-- those either loaded a native module as Lua source or announced that a
		-- library was runnable.
		const targetDir = path.join(dir, "target", spec.package or "")
		if fs.isdir(targetDir) then
			local iter = fs.readdir(targetDir)
			if iter then
				for entry in iter do
					if entry.type == "file"
						and not entry.name:match("^%.")
						and not Rock.isModuleFile(entry.name) then
						resolvedBin = entry.name
						break
					end
				end
			end
		end
	end

	return Config.new({ name = spec.package, version = spec.version, bin = resolvedBin, dependencies = deps })
end

return Rock
