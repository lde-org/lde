--- Compiles the C modules of a rock.
const fs = require("fs")
const path = require("path")

const context = require("lde-core.build.rock.context")
const getCompiler = require("lde-core.build.rock.compiler")
const getStaticLibraries = require("lde-core.native.static-libraries")
const store = require("lde-core.build.rock.store")
const tolerant = require("lde-core.native.tolerant")
const toolchain = require("lde-core.native.toolchain")

const native = {}

--- What LuaJIT would say about itself, for modules that ask before they include its header.
--- The last three are in Lua 5.1 as well, and old modules use them.
const VERSION_FLAGS = {
	"-DLUAJIT_VERSION=LuaJIT 2.1.0-beta3", "-DLUA_VERSION_NUM=501",
	"-DluaL_reg=luaL_Reg", "-DluaL_getn(L,i)=((int)lua_objlen(L,i))", "-DluaL_setn(L,i,n)=((void)0)",
}

--- A rock may bring a function of a newer Lua itself, which LuaJIT has as well. Its own comes first, and is taken.
const OWN_FIRST = "-Wl,--allow-multiple-definition"

--- Flags which each platform needs in addition.
const PLATFORM_FLAGS = { ---@type table<string, { compile: string[], link: string[] }>
	web = { compile = { "-O2" }, link = { "-r", "-nostdlib" } },
	-- compat-5.3 believes that strerror_r exists, but there is only strerror_s.
	windows = {
		-- With the last one there are functions like asprintf.
		compile = { "-O2", "-DCOMPAT53_HAVE_STRERROR_R=0", "-DCOMPAT53_HAVE_STRERROR_S=1", "-D_GNU_SOURCE", unpack(tolerant) },
		link = { "-shared", "-static-libgcc", OWN_FIRST },
	},
	macos = { compile = { "-O2", "-fPIC", unpack(tolerant) }, link = { "-shared", "-fPIC", "-undefined", "dynamic_lookup" } },
}
const OTHER_FLAGS = { compile = { "-O2", "-fPIC" }, link = { "-shared", "-fPIC", OWN_FIRST } }

--- LuaRocks accepts one string for a list of one.
---@param value string|string[]?
---@return string[]
local function toList(value)
	if type(value) == "string" then return { value } end
	return value or {}
end

---@param into string[]
---@param list string[]
---@param prefix string?
local function append(into, list, prefix)
	for _, item in ipairs(list) do into[#into + 1] = (prefix or "") .. item end
end

--- Directories of a rockspec, absolute. One that names an unknown variable is left out.
---@param rockContext lde.build.RockContext
---@param entries string|string[]?
---@return string[]
local function getDirs(rockContext, entries)
	const found = {} ---@type string[]
	for _, entry in ipairs(toList(entries)) do
		const dir = context.expand(entry, rockContext.variables)
		if dir ~= "" and not dir:find("$", 1, true) then
			found[#found + 1] = context.toPosix(path.isAbsolute(dir) and dir or path.join(rockContext.dir, dir))
		end
	end
	return found
end

---@param rockContext lde.build.RockContext
---@param module lde.NativeModule
---@param output string # Absolute.
---@return lde.build.LibraryOptions
function native.getOptions(rockContext, module, output)
	const platform = rockContext.platform
	const flags = PLATFORM_FLAGS[platform] or OTHER_FLAGS
	const luajitDir = rockContext.luajitDir
	const target = {} ---@type string[]
	target[1] = toolchain.getTargetFlag()

	const compile = {} ---@type string[]
	append(compile, target)
	append(compile, flags.compile)
	append(compile, VERSION_FLAGS)
	append(compile, toList(module.defines), "-D")
	append(compile, { rockContext.includeDir }, "-I")
	append(compile, getDirs(rockContext, module.incdirs), "-I")

	const libraries = {} ---@type string[]
	const staticLibraries = getStaticLibraries()
	if staticLibraries then append(libraries, { staticLibraries }, "-L") end
	append(libraries, getDirs(rockContext, module.libdirs), "-L")
	append(libraries, toList(module.libraries), "-l")

	const sources = {} ---@type string[]
	for index, source in ipairs(toList(module.sources)) do sources[index] = path.join(rockContext.dir, source) end

	return {
		output = output,
		compiler = getCompiler(),
		process = { stdout = "pipe", stderr = "pipe" },
		compile = compile,
		sources = sources,
		libraries = libraries,
		getLinkArguments = function(objects, file)
			const args = {} ---@type string[]
			append(args, target)
			append(args, flags.link)
			append(args, objects)
			append(args, { path.join(luajitDir, "lib", "liblde_stub.a"), "-o", file })
			-- For the web, the link of the app needs the libraries, not this one.
			if platform ~= "web" then append(args, libraries) end
			return args
		end,
	}
end

--- Starts to compile all modules.
---@param rockContext lde.build.RockContext
---@return table<string, lde.build.Pending> # By module.
function native.start(rockContext)
	-- LuaJIT looks for .so on macOS as well, and rocks rely on it.
	const extension = rockContext.platform == "windows" and ".dll" or ".so"
	const sourceDir = next(rockContext.rock.spec.external_dependencies or {}) == nil and rockContext.dir or nil
	const jobs = {} ---@type table<string, lde.build.Pending>
	for name, module in pairs(rockContext.rock.files.nativeModules) do
		const place = name:gsub("%.", path.separator) .. extension
		const output = path.join(rockContext.modulesDir, place)
		rockContext.installed[#rockContext.installed + 1] = place
		fs.mkdirAll(path.dirname(output))
		jobs[name] = store.start(native.getOptions(rockContext, module, output), sourceDir, name, dir -> rockContext.launcher:prepare({
			what = "run the C compiler", variables = context.getEnvironment(), writable = { dir },
		}))
	end
	return jobs
end

return native
