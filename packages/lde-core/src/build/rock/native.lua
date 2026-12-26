--- Native (C) module handling: spec normalization, module autodetection, and the
--- gcc/clang argument list for one module.

local path = require("path")

const toolchain = require("lde-core.native.toolchain")

local native = {}

---@class lde.rockspec.NativeGccContext
---@field packageDir string
---@field modulesDir string
---@field luajitPath string
---@field destAbs string
---@field jitOS string
---@field makePath? fun(path: string): string
---@field targetFlag? string # clang -target flag, prepended when cross-compiling
---@field extVars? table<string, string> # resolved rockspec external_dependencies

---@param ctx lde.rockspec.NativeGccContext
local function isWindowsBuild(ctx)
	const target = ctx.targetFlag or toolchain.getTargetTriple()
	return target ~= nil and target:lower():find("windows", 1, true) ~= nil
end

local function isWebBuild()
	return toolchain.getTarget()?.kind == "web"
end

---@param ctx lde.rockspec.NativeGccContext
local function shouldUseFPIC(ctx)
	const hostOS = ctx.jitOS or jit.os
	return hostOS ~= "Windows" and not isWindowsBuild(ctx) and not isWebBuild()
end

--- Placeholder-aware incdir/libdir resolution shared by the link and object
--- argument builders.
---@param entries string[]
---@param flag string
---@param dir string # package dir relative entries resolve against
---@param dirVars table<string, string>
---@param makePath fun(path: string): string
---@return string[]
local function dirArgs(entries, flag, dir, dirVars, makePath)
	const out = {}
	for _, entry in ipairs(entries) do
		const resolved = (entry:gsub("%$%(([%w_]+)%)", function(k) return dirVars[k] or "" end))
		if resolved ~= "" and not resolved:find("$", 1, true) then
			const dirPath = path.isAbsolute(resolved) ? resolved : path.join(dir, resolved)
			out[#out + 1] = flag .. makePath(dirPath)
		end
	end
	return out
end

--- A rockspec field that LuaRocks accepts as either a plain string or a list.
---@param value string|string[]?
---@return string[]
function native.asList(value)
	if type(value) == "string" then return { value } end
	return value or {}
end

--- Pure: builds the compiler argument list for one native module from its
--- normalized spec, so flag construction is unit-testable without a toolchain.
---@param src lde.rockspec.NativeModuleSpec | lde.rockspec.NormalizedNativeModule
---@param ctx lde.rockspec.NativeGccContext
---@return string[]
function native.gccArgs(src, ctx)
	local jitOS = ctx.jitOS or jit.os
	local ljPath = ctx.luajitPath
	local dir = ctx.packageDir
	local modulesDir = ctx.modulesDir
	local makePath = ctx.makePath or function(p) return p end

	local srcFiles = {}
	const sourceList = src.sources ---@cast sourceList string[]
	for _, s in ipairs(sourceList) do
		srcFiles[#srcFiles + 1] = path.join(dir, s)
	end

	local args = {}
	if ctx.targetFlag then
		args[#args + 1] = ctx.targetFlag
	end
	-- WebAssembly has no shared libraries: this makes one object file of all sources.
	if isWebBuild() then
		args[#args + 1] = "-r"
		args[#args + 1] = "-nostdlib"
	else
		args[#args + 1] = "-shared"
	end
	if shouldUseFPIC(ctx) then
		args[#args + 1] = "-fPIC"
	end
	args[#args + 1] = "-DLUAJIT_VERSION=LuaJIT 2.1.0-beta3"
	args[#args + 1] = "-DLUA_VERSION_NUM=501"
	args[#args + 1] = "-I" .. path.join(ljPath, "include")
	const defines = src.defines or {} ---@cast defines string[]
	for _, d in ipairs(defines) do args[#args + 1] = "-D" .. d end
	if jitOS == "Windows" then
		-- compat-5.3 selects strerror_r when _XOPEN_SOURCE >= 600 (which
		-- lprefix.h defines), but UCRT only provides strerror_s.
		args[#args + 1] = "-DCOMPAT53_HAVE_STRERROR_R=0"
		args[#args + 1] = "-DCOMPAT53_HAVE_STRERROR_S=1"
	end
	-- incdirs/libdirs entries may be absolute, package-relative, or $(VAR)
	-- placeholders (unknown vars are skipped).
	const dirVars = {
		LUA_INCDIR = path.join(ljPath, "include"),
		LUA_LIBDIR = path.join(ljPath, "lib"),
		PREFIX = modulesDir,
		LUADIR = modulesDir,
		LIBDIR = modulesDir,
	}
	if ctx.extVars then
		for k, v in pairs(ctx.extVars) do dirVars[k] = v end
	end

	const incdirs = src.incdirs or {} ---@cast incdirs string[]
	for _, flag in ipairs(dirArgs(incdirs, "-I", dir, dirVars, makePath)) do args[#args + 1] = flag end
	for _, s in ipairs(srcFiles) do args[#args + 1] = s end
	-- Dev modules bind lua_* through the fork's hidden trampolines (ldesym1):
	-- one shared LuaJIT in the process, no exported API, no per-DLL copy on
	-- Windows.
	args[#args + 1] = path.join(ljPath, "lib", "liblde_stub.a")
	args[#args + 1] = "-o"
	args[#args + 1] = ctx.destAbs
	args[#args + 1] = "-L" .. path.join(ljPath, "lib")
	const libdirs = src.libdirs or {} ---@cast libdirs string[]
	for _, flag in ipairs(dirArgs(libdirs, "-L", dir, dirVars, makePath)) do args[#args + 1] = flag end
	-- The libraries of a web module are for the link of the app.
	if isWebBuild() then return args end
	if jitOS == "OSX" then
		args[#args + 1] = "-undefined"; args[#args + 1] = "dynamic_lookup"
	end
	const libraries = src.libraries or {} ---@cast libraries string[]
	for _, l in ipairs(libraries) do args[#args + 1] = "-l" .. l end
	return args
end

---@param ctx lde.rockspec.NativeGccContext
---@return table<string, string>
local function rockspecDirVars(ctx)
	const ljPath = ctx.luajitPath
	const dirVars = {
		LUA_INCDIR = path.join(ljPath, "include"),
		LUA_LIBDIR = path.join(ljPath, "lib"),
		PREFIX = ctx.modulesDir,
		LUADIR = ctx.modulesDir,
		LIBDIR = ctx.modulesDir,
	}
	if ctx.extVars then
		for k, v in pairs(ctx.extVars) do dirVars[k] = v end
	end
	return dirVars
end

--- `cc -c` arguments for one source of a native module: the same include,
--- define and target flags as the shared link, without anything link-only.
--- Used to produce relocatable objects that `lde compile` links into the
--- executable. The dev `.so` keeps being built separately.
---@param src lde.rockspec.NativeModuleSpec | lde.rockspec.NormalizedNativeModule
---@param ctx lde.rockspec.NativeGccContext
---@param source string # absolute source path
---@param objectPath string # absolute object path
---@return string[]
function native.gccObjectArgs(src, ctx, source, objectPath)
	const jitOS = ctx.jitOS or jit.os
	const ljPath = ctx.luajitPath
	const dir = ctx.packageDir
	const makePath = ctx.makePath or function(p) return p end

	local args = {}
	if ctx.targetFlag then
		args[#args + 1] = ctx.targetFlag
	end
	args[#args + 1] = "-c"
	if shouldUseFPIC(ctx) then
		args[#args + 1] = "-fPIC"
	end
	args[#args + 1] = "-DLUAJIT_VERSION=LuaJIT 2.1.0-beta3"
	args[#args + 1] = "-DLUA_VERSION_NUM=501"
	args[#args + 1] = "-I" .. path.join(ljPath, "include")
	for _, d in ipairs(native.asList(src.defines)) do args[#args + 1] = "-D" .. d end
	if jitOS == "Windows" then
		args[#args + 1] = "-DCOMPAT53_HAVE_STRERROR_R=0"
		args[#args + 1] = "-DCOMPAT53_HAVE_STRERROR_S=1"
	end
	const dirVars = rockspecDirVars(ctx)
	for _, flag in ipairs(dirArgs(native.asList(src.incdirs), "-I", dir, dirVars, makePath)) do args[#args + 1] = flag end
	args[#args + 1] = source
	args[#args + 1] = "-o"
	args[#args + 1] = objectPath
	return args
end

--- Library tokens a statically linked native module needs at the final link:
--- the rockspec's `libdirs`/`libraries`. LuaJIT is not included: the executable
--- already links its own.
---@param src lde.rockspec.NativeModuleSpec | lde.rockspec.NormalizedNativeModule
---@param ctx lde.rockspec.NativeGccContext
---@return string[]
function native.linkLibArgs(src, ctx)
	const dir = ctx.packageDir
	const makePath = ctx.makePath or function(p) return p end
	const dirVars = rockspecDirVars(ctx)
	const out = {}
	for _, flag in ipairs(dirArgs(native.asList(src.libdirs), "-L", dir, dirVars, makePath)) do out[#out + 1] = flag end
	for _, l in ipairs(native.asList(src.libraries)) do out[#out + 1] = "-l" .. l end
	return out
end

return native
