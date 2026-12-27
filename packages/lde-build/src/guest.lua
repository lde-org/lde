--- The state of a build script. It has the plain functions of Lua, and `require("lde-build")` for everything else:
--- nothing that reads a file, starts a program, or gets at memory.

const guest = {}

---@interface lde.build.GuestChunk
---@field setMode fun(self: Self, mode: "text"): Self
---@field call fun(self: Self, ...: unknown): ...

---@interface lde.build.GuestState
---@field load fun(self: lde.build.GuestState, code: string, name: string?): lde.build.GuestChunk
---@field setMemoryLimit fun(self: lde.build.GuestState, bytes: integer)
---@field setHook fun(self: lde.build.GuestState, hook: fun(), mask: "count", count: integer)

--- What a build script can use of Lua. `load` and its kind are missing as they take bytecode, which can do anything,
--- and `getfenv` as it leads to everything that is missing here.
const GLOBALS = {
	"assert", "error", "getmetatable", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget", "rawset", "select",
	"setmetatable", "tonumber", "tostring", "type", "unpack", "xpcall", "_VERSION", "bit", "coroutine", "math", "table",
}

--- What to use instead of something that is missing.
const INSTEAD = { ---@type table<string, string>
	os = "os.getenv(name), build:sh(command)", io = "build:read(file), build:write(file, text), build:sh(command)",
	package = "require", loadstring = "require", load = "require", dofile = "require", loadfile = "require",
	debug = "build.packageDir", ffi = "build:lua(file)",
}

const METHODS = {
	"feature", "dependency", "env", "commit", "fetch", "write", "read", "extract", "copy", "delete", "move", "exists", "sh", "lua",
}

const MEMORY_BYTES = 512 * 1024 * 1024
const PROCESSOR_SECONDS = 60 -- Unless the options say something else.
const INSTRUCTIONS_BETWEEN_CHECKS = 1000000

--- Runs in the state of the build script, so it can use nothing from here. Only strings and functions get there:
--- lists are joined by newlines.
---@param source string
---@param globals string
---@param instead fun(name: string): string?
---@param findModule fun(name: string): string?, string? # The text of a module, and where it is from.
---@param show fun(text: string) # Prints.
---@param outDir string
---@param cacheDir string
---@param packageDir string
---@param gccBin string
---@param target string
---@param features string
---@param about fun(field: string): string? # What lde.json says.
---@param names string # Of the functions that follow.
---@param ... fun(...: unknown): ...
local function setup(source, globals, instead, findModule, show, outDir, cacheDir, packageDir, gccBin, target, features, about, names, ...)
	-- The hook that ends a script which takes too long does not run in compiled code.
	jit.off()
	jit.flush()
	const build = { outDir = outDir, cacheDir = cacheDir, packageDir = packageDir, gccBin = gccBin, target = target }
	const manifest = { ---@type table<string, string | string[] | nil>
		name = about("name"), version = about("version"), description = about("description"), license = about("license"),
	}
	const authors = {} ---@type string[]
	for author in (about("authors") or ""):gmatch("[^\n]+") do authors[#authors + 1] = author end
	manifest.authors = authors
	build.manifest = manifest
	const isEnabled = {} ---@type table<string, boolean>
	for feature in features:gmatch("[^\n]+") do isEnabled[feature] = true end
	build.features = isEnabled

	const methods = { ... }
	local index = 0
	for name in names:gmatch("[^\n]+") do
		index += 1
		const method = methods[index]
		build[name] = function(_, ...) return method(...) end
	end

	const made = build --[[@as unknown]] --[[@as { scan: (fun(self: unknown, rel: string, glob: string?): string), cc: (fun(self: unknown, ...: string): string, string), make: (fun(self: unknown, ...: string): string), env: (fun(self: unknown, name: string): string?) }]]
	const scan, cc, make = made.scan, made.cc, made.make
	---@param rel string
	---@param glob string?
	function build:scan(rel, glob)
		const files = {} ---@type string[]
		for file in scan(self, rel, glob):gmatch("[^\n]+") do files[#files + 1] = file end
		return files
	end
	---@param args string[]
	function build:cc(args) return cc(self, unpack(args)) end
	---@param args string[]?
	function build:make(args) return make(self, unpack(args or {})) end

	const all, env = _G --[[@as table<string, unknown>]], {} ---@type table<string, unknown>, table<string, unknown>
	for name in globals:gmatch("[^\n]+") do env[name] = all[name] end
	-- Text can be turned into bytecode, but nothing takes it.
	const text = {} ---@type table<string, unknown>
	for name, method in pairs(string) do text[name] = name ~= "dump" and method or nil end
	env.string = text
	const ofStrings = getmetatable("") --[[@as { __index: unknown, __metatable: unknown }]]
	ofStrings.__index, ofStrings.__metatable = text, false
	env.jit = { os = jit.os, arch = jit.arch }
	env._G = env
	env.print = function(...)
		const parts = {} ---@type string[]
		for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
		show(table.concat(parts, "\t"))
	end

	---@param key unknown
	local function missingOfOs(_, key) error("a build.lua has no `os." .. tostring(key) .. "`. Use " .. tostring(instead("os")), 2) end
	env.os = setmetatable({
		---@param name string
		---@return string?
		getenv = name -> made.env(build, name),
	}, { __index = missingOfOs, __metatable = false })

	---@param code string
	---@param name string
	local function compile(code, name)
		const chunk, err = load(code, name, "t", env)
		if not chunk then error(err, 0) end
		return chunk
	end
	const loaded = { ["lde-build"] = build, ["lpm-build"] = build, bit = bit, jit = env.jit, string = text, table = table, math = math, os = env.os } ---@type table<string, unknown>
	const loading = { "build.lua" } ---@type string[] # Who requires whom at the moment.
	---@param name string
	env.require = function(name)
		if loaded[name] ~= nil then return loaded[name] end
		const code, place = findModule(name)
		if not code then
			const other = instead(name)
			error("a build.lua cannot require '" .. tostring(name) .. "'" .. (other and ". Use " .. other or "")
				.. (#loading > 1 and "\n  " .. table.concat(loading, " requires ") .. " requires " .. tostring(name) or ""), 2)
		end
		loaded[name] = true
		loading[#loading + 1] = name
		const result = compile(code, "@" .. (place or name))(name)
		loading[#loading] = nil
		if result ~= nil then loaded[name] = result end
		return loaded[name]
	end

	---@param key unknown
	local function missing(_, key)
		const name = tostring(key)
		const other = instead(name)
		if other then error("a build.lua has no `" .. name .. "`. Use " .. other, 2) end
		return nil
	end
	setmetatable(env, { __metatable = false, __index = missing })
	compile(source, "@build.lua")()
end

--- Ends the process once the script has used up its time. An error would not do, as the script could catch it.
---@param state lde.build.GuestState
---@param seconds number
---@param onTimeout fun(): never
---@return fun(call: fun(...: unknown): ...): fun(...: unknown): ... # For functions whose time does not count.
local function limit(state, seconds, onTimeout)
	state:setMemoryLimit(MEMORY_BYTES)
	local notCounted, isOutside = 0, false
	const startedAt = os.clock()
	state:setHook(function()
		if not isOutside and os.clock() - startedAt - notCounted > seconds then onTimeout() end
	end, "count", INSTRUCTIONS_BETWEEN_CHECKS)

	---@param call fun(...: unknown): ...
	return function(call)
		---@param before number
		---@param isDone boolean
		---@param ... unknown
		local function finish(before, isDone, ...)
			notCounted += os.clock() - before
			isOutside = false
			if not isDone then error((...), 0) end
			return ...
		end
		return function(...)
			const before = os.clock()
			isOutside = true
			return finish(before, pcall(call, ...))
		end
	end
end

---@class lde.build.GuestOptions
---@field findModule fun(name: string): string?, string? # The text of a module of the package or its dependencies.
---@field show fun(text: string) # Gets what the script prints.
---@field seconds number? # Of processor time.
---@field onTimeout fun(): never # Has to end the process.

--- Runs a build script.
---@param state lde.build.GuestState
---@param build lde.build.Instance
---@param source string
---@param options lde.build.GuestOptions
function guest.run(state, build, source, options)
	const untimed = limit(state, options.seconds or PROCESSOR_SECONDS, options.onTimeout)
	const features = {} ---@type string[]
	for feature in pairs(build.features) do features[#features + 1] = feature end

	const manifest = build.manifest
	const about = { ---@type table<string, string?>
		name = manifest.name, version = manifest.version, description = manifest.description, license = manifest.license,
		authors = table.concat(manifest.authors, "\n"),
	}
	const all = build --[[@as unknown]] --[[@as table<string, fun(self: lde.build.Instance, ...: unknown): ...>]]
	const names, calls = {}, {} ---@type string[], (fun(...: unknown): ...)[]
	for index, name in ipairs(METHODS) do
		names[index] = name
		const method = assert(all[name])
		calls[index] = untimed(function(...) return method(build, ...) end)
	end
	-- Lists do not get from one state to the other.
	names[#names + 1] = "scan"
	---@param rel string
	---@param glob string?
	local function scan(rel, glob) return table.concat(build:scan(rel, glob), "\n") end
	calls[#calls + 1] = untimed(scan --[[@as fun(...: unknown): ...]])
	names[#names + 1] = "cc"
	calls[#calls + 1] = untimed(function(...) return build:cc({ ... } --[[@as string[] ]]) end)
	names[#names + 1] = "make"
	calls[#calls + 1] = untimed(function(...) return build:make({ ... } --[[@as string[] ]]) end)

	state:load(string.dump(setup), "@lde-build"):call(
		source, table.concat(GLOBALS, "\n"),
		---@param name string
		---@return string?
		name -> INSTEAD[name],
		untimed(options.findModule --[[@as fun(...: unknown): ...]]), untimed(options.show --[[@as fun(...: unknown): ...]]),
		build.outDir, build.cacheDir, build.packageDir, build.gccBin, build.target, table.concat(features, "\n"),
		---@param field string
		---@return string?
		field -> about[field],
		table.concat(names, "\n"),
		unpack(calls)
	)
end

return guest
