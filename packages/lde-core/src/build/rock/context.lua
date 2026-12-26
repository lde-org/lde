--- What the backends know about the rock they build.
const env = require("env")
const path = require("path")

const builder = require("lde-core.native.builder")
const dirs = require("lde-core.home.dirs")
const external = require("lde-core.build.rock.external")
const toolchain = require("lde-core.native.toolchain")

const context = {}

---@class lde.build.RockContext
---@field dir string # Where its source is.
---@field modulesDir string # Where modules are installed, those of other packages as well.
---@field outputDir string # Where its programs are installed.
---@field rock lde.Rock
---@field build rocked.raw.Build
---@field platform string # That it is built for: "linux", "macos", "windows", "web" and so on.
---@field luajitDir string # Empty for a rock with nothing to compile.
---@field variables table<string, string> # What $(NAME) means in the rockspec.

--- How a build backend of LuaRocks is run. All of them leave `build.install` to `files`.
---@interface lde.build.RockBackend
---@field run fun(context: lde.build.RockContext): boolean?, string?, lde.build.Deferred? # The last one if compilers are still running.

const HOST_PLATFORMS = { Windows = "windows", OSX = "macos", Linux = "linux" }

const LIBRARY_FLAGS = { ---@type table<string, string>
	web = "-r -nostdlib",
	macos = "-bundle -undefined dynamic_lookup",
}

--- Paths with "/", as a shell which make starts takes "\" away.
---@param file string
---@return string
function context.toPosix(file)
	return jit.os == "Windows" and (file:gsub("\\", "/")) or file
end

---@param luajitDir string
---@param modulesDir string
---@param platform string
---@return table<string, string>
local function getVariables(luajitDir, modulesDir, platform)
	const toPosix = context.toPosix
	const include, libraries = toPosix(path.join(luajitDir, "include")), toPosix(path.join(luajitDir, "lib"))
	const modules = toPosix(modulesDir)
	const isPositionIndependent = platform ~= "windows" and platform ~= "web"
	return {
		LUA = toPosix(env.execPath() or ""),
		LUA_INCDIR = include,
		LUA_LIBDIR = libraries,
		-- Not LuaJIT itself but what leads to the one which runs already.
		LUALIB = "liblde_stub.a",
		LUA_LIBFILE = libraries .. "/liblde_stub.a",
		-- Some rocks look for Lua by themselves (cqueues). They must not find the one of the system.
		CPPFLAGS = "-I" .. include,
		-- Set in any case, as a command may use it without asking.
		CFLAGS = isPositionIndependent and "-O2 -fPIC" or "-O2",
		LIBFLAG = LIBRARY_FLAGS[platform] or "-shared",
		INST_LIBDIR = modules,
		INST_LUADIR = modules,
		LUADIR = modules,
		LIBDIR = modules,
		PREFIX = modules,
	}
end

---@param rock lde.Rock
---@param outputDir string
---@return lde.build.RockContext?
---@return string? err
function context.new(rock, outputDir)
	const target = toolchain.getTarget()
	const platform = target and target.platform or HOST_PLATFORMS[jit.os] or "unix"
	const modulesDir = path.dirname(outputDir)
	-- LuaJIT may have to be downloaded, which would be for nothing if there is only Lua to copy.
	const luajitDir = rock:needsCompiler() and assert(builder.get():getLuajitPath(target)) or ""
	const variables = getVariables(luajitDir, modulesDir, platform)
	const found, err = external.find(rock.spec.external_dependencies or {}, rock.spec.package or "?")
	if not found then return nil, err end
	for name, value in pairs(found) do variables[name] = value end

	return {
		dir = rock.dir,
		modulesDir = modulesDir,
		outputDir = outputDir,
		rock = rock,
		build = rock.spec.build,
		platform = platform,
		luajitDir = luajitDir,
		variables = variables,
	}
end

--- Replaces each $(NAME).
---@param text string
---@param variables table<string, string>
---@return string
function context.expand(text, variables)
	return (text:gsub("%$%(([%w_]+)%)", name -> variables[name] or ""))
end

--- What the compiler and its helpers need to find each other: on Windows, lde brings them.
---@return table<string, string>
function context.getEnvironment()
	const searchPath = env.var("PATH") or ""
	const programs = path.join(dirs.getMingwDir(), "bin")
	if jit.os ~= "Windows" or searchPath:find(programs, 1, true) then return {} end
	return { PATH = programs .. ";" .. searchPath }
end

return context
