--- What the backends know about the rock they build.
const env = require("env")
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")

const builder = require("lde-core.native.builder")
const dirs = require("lde-core.home.dirs")
const getCompiler = require("lde-core.build.rock.compiler")
const external = require("lde-core.build.rock.external")
const Launcher = require("lde-core.build.rock.launcher")
const backend = require("lde-core.package.rock.backend")
const links = require("lde-core.build.rock.links")
const lua = require("lde-core.run.lua-program")
const programs = require("lde-core.build.rock.programs")
const getSearchPath = require("lde-core.native.search-path")
const getStaticLibraries = require("lde-core.native.static-libraries")
const ownCompiler = require("lde-core.native.own-compiler")
const shims = require("lde-core.native.shims")
const tolerant = require("lde-core.native.tolerant")
const toolchain = require("lde-core.native.toolchain")
const weakenStub = require("lde-core.native.weak-stub")

const context = {}

---@class lde.build.RockContext
---@field dir string # Where its source is.
---@field modulesDir string # Where modules are installed, those of other packages as well.
---@field outputDir string # Where its programs are installed.
---@field stageDir string # Where a build system of its own installs, in `lua`, `lib` and `bin`.
---@field installed string[] # What it has put into `modulesDir`, relative to that.
---@field shims lde.Shims? # Compilers which link what lde needs.
---@field rock lde.Rock
---@field build rocked.raw.Build
---@field platform string # That it is built for: "linux", "macos", "windows", "web" and so on.
---@field includeDir string # The headers of LuaJIT, and those which other rocks have put beside them.
---@field luajitDir string # Empty for a rock with nothing to compile.
---@field variables table<string, string> # What $(NAME) means in the rockspec.
---@field externalDirs string[] # Where the user says that libraries are.
---@field launcher lde.build.RockLauncher # Starts programs.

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
---@param includeDir string
---@param stageDir string
---@param platform string
---@param lde lde.Shims?
---@return table<string, string>
local function getVariables(luajitDir, includeDir, stageDir, platform, lde)
	const toPosix = context.toPosix
	const include, libraries = toPosix(includeDir), toPosix(path.join(luajitDir, "lib"))
	const stage = toPosix(stageDir)
	const compiler = lde?.compiler or toolchain.getCCCommand()
	const staticLibraries = getStaticLibraries()
	-- `make` starts it on Windows, and that finds no scripts.
	const interpreter = lde?.interpreter or jit.os == "Windows" and lua.getExecutable() or env.execPath() or ""
	const isPositionIndependent = platform ~= "windows" and platform ~= "web"
	return {
		LUA = toPosix(interpreter),
		LUA_DIR = toPosix(luajitDir),
		LUA_BINDIR = toPosix(path.dirname(interpreter)),
		LUA_VERSION = "5.1",
		CC = compiler,
		LD = compiler,
		MAKE = toolchain.getMakeBin(),
		AR = "ar", RANLIB = "ranlib", CP = "cp", RM = "rm", MKDIR = "mkdir", CMAKE = "cmake",
		LIB_EXTENSION = platform == "windows" and "dll" or "so",
		OBJ_EXTENSION = "o",
		LUA_INCDIR = include,
		LUA_LIBDIR = libraries,
		-- Not LuaJIT itself but what leads to the one which runs already.
		LUALIB = "liblde_stub.a",
		LUA_LIBFILE = libraries .. "/liblde_stub.a",
		-- Some rocks look for Lua by themselves (cqueues). They must not find the one of the system.
		CPPFLAGS = "-I" .. include,
		-- Set in any case, as a command may use it without asking.
		CFLAGS = platform == "windows" and "-O2 -D_GNU_SOURCE " .. table.concat(tolerant, " ") or isPositionIndependent and "-O2 -fPIC" or "-O2",
		LIBFLAG = (LIBRARY_FLAGS[platform] or "-shared") .. (staticLibraries and " -static-libgcc -L" .. toPosix(staticLibraries) or ""),
		INST_LIBDIR = stage .. "/lib",
		INST_LUADIR = stage .. "/lua",
		LIBDIR = stage .. "/lib",
		LUADIR = stage .. "/lua",
		BINDIR = stage .. "/bin",
		CONFDIR = stage .. "/conf",
		DOCDIR = stage .. "/doc",
		PREFIX = stage,
	}
end

--- A backend may put headers of its rock there, for those which are built later. So a project has a copy of its own then.
---@param modulesDir string
---@param luajitDir string
---@param mayShare boolean
---@param isWritten boolean
---@return string?
local function getIncludeDir(modulesDir, luajitDir, mayShare, isWritten)
	const own, shared = path.join(luajitDir, "include"), path.join(modulesDir, ".tree", "include")
	if not mayShare then return own end
	if not isWritten then return fs.isdir(shared) and shared or own end
	fs.mkdirAll(shared)
	return fs.copy(own, shared) and shared or nil
end

--- Where the other rocks have what is no module, as LuaRocks 3.13 names it: NAME_ROCKDIR.
---@param variables table<string, string>
---@param spec rocked.raw.Output
---@param modulesDir string
local function addRockDirs(variables, spec, modulesDir)
	for _, list in ipairs({ spec.dependencies or {}, spec.build_dependencies or {} }) do
		for _, dependency in ipairs(list) do
			const name = (rocked.parseDependency(dependency) or ""):match("[^/]+$") or ""
			const versionsDir = path.join(modulesDir, ".tree", "lib", "luarocks", "rocks-5.1", name)
			const version = fs.isdir(versionsDir) and (fs.readdir(versionsDir) or || -> nil)()
			const dir = version and path.join(versionsDir, version.name) or path.join(modulesDir, name)
			if name ~= "" and fs.isdir(dir) then variables[name:upper() .. "_ROCKDIR"] = context.toPosix(dir) end
		end
	end
end

---@param package lde.Package
---@param rock lde.Rock
---@param outputDir string
---@return lde.build.RockContext?
---@return string? err
function context.new(package, rock, outputDir)
	const target = toolchain.getTarget()
	const platform = target and target.platform or HOST_PLATFORMS[jit.os] or "unix"
	const modulesDir = path.dirname(outputDir)
	-- LuaJIT may have to be downloaded, which would be for nothing if there is only Lua to copy.
	const luajitDir = rock:needsCompiler() and builder.getLuajitDir(target) or ""
	if platform == "macos" and luajitDir ~= "" then weakenStub(path.join(luajitDir, "lib", "liblde_stub.a")) end
	-- The same place in a tree as with LuaRocks: some makefiles look for the headers of other rocks from there.
	const spec = rock.spec
	const stageDir = path.join(modulesDir, ".tree", "lib", "luarocks", "rocks-5.1", path.basename(outputDir), spec.version or "0")
	const lde = platform ~= "web" and shims.get(luajitDir, getCompiler()) or nil
	const includeDir = getIncludeDir(modulesDir, luajitDir, platform ~= "web", not backend.isOwn(rock.buildType))
	if not includeDir then return nil, "Cannot copy the headers of LuaJIT from " .. luajitDir end
	const variables = getVariables(luajitDir, includeDir, stageDir, platform, lde)
	const found, err = external.find(rock.spec.external_dependencies or {}, rock.spec.package or "?", rock:needsCompiler())
	if not found then return nil, err end
	for name, value in pairs(found) do variables[name] = value end
	addRockDirs(variables, spec, modulesDir)

	const created = {
		dir = rock.dir,
		modulesDir = modulesDir,
		outputDir = outputDir,
		stageDir = stageDir,
		installed = {},
		shims = lde,
		rock = rock,
		build = rock.spec.build,
		platform = platform,
		luajitDir = luajitDir,
		includeDir = includeDir,
		variables = variables,
		externalDirs = external.getChosenDirs(rock.spec.external_dependencies or {}),
	} --[[@as lde.build.RockContext]]
	created.launcher = Launcher.new(package, created)
	return created
end

--- Replaces each $(NAME).
---@param text string
---@param variables table<string, string>
---@return string
function context.expand(text, variables)
	return (text:gsub("%$%(([%w_]+)%)", name -> variables[name] or ""))
end

--- Not in the environment: makefiles, configure and libtool have own ideas about these if nobody names them, like `rm -f`.
const ONLY_FOR_ROCKSPECS = {
	LUALIB = true, LUA_LIBDIR = true, RM = true, CP = true, MKDIR = true, AR = true, RANLIB = true, LD = true, MAKE = true, CMAKE = true, LIB_EXTENSION = true, OBJ_EXTENSION = true,
} ---@type table<string, true>

--- All variables, for a build system which is started in this environment.
---@param rockContext lde.build.RockContext
---@return table<string, string>
function context.getBuildEnvironment(rockContext)
	const variables = context.getEnvironment(rockContext)
	for name, value in pairs(rockContext.variables) do
		if not ONLY_FOR_ROCKSPECS[name] then variables[name] = value end
	end
	return variables
end

---@param searchPath string
---@return string? dir
local function findOwnCompiler(searchPath)
	const own = ownCompiler.find()
	if not own then return nil end
	if path.isAbsolute(own) then return path.dirname(own) end
	for dir in searchPath:gmatch("[^;]+") do
		if fs.exists(path.join(dir, own)) or fs.exists(path.join(dir, own .. ".exe")) then return dir end
	end
	return nil
end

--- What the compiler and its helpers need to find each other: on Windows, lde brings them. Elsewhere its wrappers come
--- first, as many a makefile just says `gcc`.
---@param rockContext lde.build.RockContext?
---@return table<string, string>
function context.getEnvironment(rockContext)
	const searchPath = getSearchPath()
	const isWindows = jit.os == "Windows"
	const compilers = isWindows and path.join(dirs.getMingwDir(), "bin") or rockContext?.shims?.dir
	const places = {} ---@type string[]
	-- The tools of lde have a compiler, too. One that the user has chosen comes before it.
	places[1] = isWindows and findOwnCompiler(searchPath) or nil
	if compilers and not (isWindows and searchPath:find(compilers, 1, true)) then places[#places + 1] = compilers end
	if isWindows and rockContext then places[#places + 1] = path.dirname(lua.getExecutable()) end
	if rockContext then places[#places + 1] = programs.getDir(rockContext.modulesDir) end
	if #places == 0 then return {} end
	places[#places + 1] = searchPath
	const variables = { PATH = table.concat(places, isWindows and ";" or ":") } ---@type table<string, string>
	if rockContext?.shims then variables.LDE_LINKS = links.prepare(rockContext) end
	return variables
end

return context
