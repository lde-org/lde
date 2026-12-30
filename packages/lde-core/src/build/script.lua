--- Runs the build.lua of a package, in a Lua state of its own.
const fs = require("fs")
const path = require("path")
const util = require("util")

const confinement = require("lde-core.build.confinement")
const describeCompiler = require("lde-core.native.compiler").describe
const errors = require("lde-core.base.error")
const link = require("lde-core.build.link")
const origin = require("lde-core.build.origin")
const packages = require("lde-core.package")
const featureFlags = require("lde-core.package.features")
const sandbox = require("lde-core.sandbox")
const toolchain = require("lde-core.native.toolchain")

const script = {}

--- With which a worker ends whose script took too long.
script.TIMEOUT_CODE = 90

--- What it used, in the output directory. See `lde-build.usage`.
script.USAGE_FILE = ".lde-build-used"

---@param modulesDir string
---@param alias string
---@return string
local function locate(modulesDir, alias)
	const place = path.join(modulesDir, alias)
	return link.getSource(place) or place
end

--- Where the dependencies which a build script may use really are, by their alias. A build may keep these paths, and
--- be used by other projects than this one. An optional one which no feature
--- turns on is left out. Those for development are only there for the package that is worked on.
---@param package lde.Package
---@param modulesDir string # Where the project has them.
---@return table<string, string>
function script.getDependencyDirs(package, modulesDir)
	const enabled = featureFlags.enabledDependencies(featureFlags.of(package), package:getFeatures())
	const dirs = {} ---@type table<string, string>
	for alias, info in pairs(package:getDependencies()) do
		if not info.optional or enabled[alias] then dirs[alias] = locate(modulesDir, alias) end
	end
	for alias, info in pairs(package:getDevDependencies()) do
		const dir = path.join(modulesDir, alias)
		if (not info.optional or enabled[alias]) and fs.exists(dir) then dirs[alias] = locate(modulesDir, alias) end
	end
	return dirs
end

--- What a build script may read besides its dependencies: those they have themselves. A package of the user may read all
--- there is in its project. A downloaded one must not, as others in there may be private.
---@param dependencies table<string, string> # Of the package.
---@param modulesDir string
---@param isOwn boolean
---@return table<string, string> # By alias. Their code may require each other.
function script.getReadable(dependencies, modulesDir, isOwn)
	const found = {} ---@type table<string, string>
	if isOwn then
		for entry in fs.readdir(modulesDir) or || -> nil do
			if entry.name:sub(1, 1) ~= "." then found[entry.name] = locate(modulesDir, entry.name) end
		end
		return found
	end

	---@param alias string
	---@param dir string
	local function add(alias, dir)
		if found[alias] then return end
		found[alias] = dir
		-- What has a build of its own is somewhere else, and does not say what it needs.
		const package = path.basename(dir) == "src" and packages.open(path.dirname(dir))
		if not package then return end
		for name in pairs(package:getDependencies()) do
			if fs.exists(path.join(modulesDir, name)) then add(name, locate(modulesDir, name)) end
		end
	end
	for alias, dir in pairs(dependencies) do add(alias, dir) end
	return found
end

---@class lde.build.ScriptJob
---@field outDir string
---@field modulesDir string
---@field dependencies table<string, string> # See `getDependencyDirs`.
---@field readable table<string, string> # See `getReadable`.
---@field ask fun(need: lde.build.Need): string? # Halts the script until there is an answer. Does not return if it is no.
---@field capture lde.buildLog.Capture? # Gets what the script prints, instead of the terminal.
---@field executable string? # An lde to lock things in with.
---@field objectsDir string? # For the object files of this package, and only of this one.

---@class lde.build.TrackedJob: lde.build.ScriptJob
---@field usage lde.build.Usage

--- A module of the package or of one of its dependencies, as text.
---@param job lde.build.TrackedJob
---@param ownName string
---@param name string
---@return string? source
---@return string? place # Short, for errors.
local function findModule(job, ownName, name)
	if type(name) ~= "string" or name:find("[/\\%z]") then return nil end
	const alias, rest = name:match("^([^.]+)%.?(.*)$")
	const dir = alias == ownName and job.outDir or alias and (job.dependencies[alias] or job.readable[alias])
	if not dir then return nil end
	const base = rest == "" and dir or path.join(dir, ((rest or ""):gsub("%.", path.separator)))
	for _, file in ipairs({ base .. ".lua", path.join(base, "init.lua") }) do
		const real = fs.isfile(file) and fs.realpath(file)
		const root = (fs.realpath(dir) or dir) .. path.separator
		-- Also if it is missing: it would be found before the other one.
		job.usage:file(file)
		if real and real:sub(1, #root) == root then return fs.read(file), alias .. file:sub(#dir + 1) end
	end
	return nil
end

---@param package lde.Package
---@param job lde.build.TrackedJob
---@param compiler string
---@return lde.build.Options
local function getBuildOptions(package, job, compiler)
	const target, config = toolchain.getTarget(), package:readConfig()
	const isAllowed = {} ---@type table<string, true>
	---@param need lde.build.Need
	---@return string
	local function expect(need) return job.ask(need) or error("lde has no answer for " .. need, 0) end
	return {
		manifest = {
			name = config.name, version = config.version or "0.0.0",
			description = config.description, license = config.license, authors = config.authors or {},
		},
		usage = job.usage,
		outDir = job.outDir,
		packageDir = package:getDir(),
		compiler = compiler,
		target = toolchain.getTargetTriple(),
		targetFlag = toolchain.getTargetFlag(),
		isWindows = (target and target.platform == "windows") or (not target and jit.os == "Windows"),
		captureLog = job.capture,
		luaProgram = job.executable,
		modulesDir = job.modulesDir,
		features = package:getFeatures(),
		dependencies = job.dependencies,
		-- This may download LuaJIT, which a build script without C code does not need.
		getLuajitDir = util.lazy(|| -> expect("luajit")),
		getMake = util.lazy(|| -> expect("make")),
		ensureWasm = target?.kind == "web" and util.lazy(|| -> expect("wasm")) or nil,
		request = function(action)
			if not isAllowed[action] then job.ask(action) end
			isAllowed[action] = true
		end,
		getVariable = function(name)
			if name == "LDE_OUTPUT_DIR" or name == "LPM_OUTPUT_DIR" then return job.outDir end
			if type(name) ~= "string" or not name:find("^[%w_()]+$") then error("not the name of a variable: " .. tostring(name), 0) end
			return job.ask("env:" .. name)
		end,
		getCommit = util.lazy(|| -> job.ask("commit")),
	}
end

--- Locks this process in, if it is one of its own, and what it starts.
---@param options lde.build.Options
---@param job lde.build.ScriptJob
---@param temporaryDir string
---@param isOwn boolean
---@return lde.sandbox.Policy?
local function confine(options, job, temporaryDir, isOwn)
	const executable = job.executable
	options.variables = { CC = toolchain.getCCCommand(), MAKE = toolchain.getMakeBin(), LDE_OUTPUT_DIR = job.outDir }
	const resourceCompiler = toolchain.getResourceCompiler()
	if resourceCompiler then options.variables.RC = resourceCompiler end
	if not executable then return nil end
	sandbox.limit()
	if not sandbox.isSupported() then return nil end
	const cacheDir = path.normalize(path.join(job.outDir, "..", ".lde-cache", path.basename(job.outDir)))
	-- What is moved from there keeps its rights on Windows, so it has to be open before anything is in there.
	if jit.os == "Windows" then fs.mkdirAll(cacheDir) end
	const readable = {} ---@type string[]
	for _, dir in pairs(job.readable) do readable[#readable + 1] = dir end
	const tools = confinement.forTools({
		packageDir = options.packageDir, outDir = job.outDir, temporaryDir = temporaryDir, executable = executable, readable = readable,
		cacheDir = cacheDir, modulesDir = job.modulesDir, isOwn = isOwn,
	}, options.variables)
	sandbox.prepare(tools)
	options.wrap = function(program, args) return sandbox.wrap(executable, tools, program, args) end
	const policy = confinement.forWorker(tools, executable, require("lde-core.build.log").pathFor(job.outDir))
	const objects = job.objectsDir
	if objects and jit.os == "Linux" then
		-- Only for this process: what it starts could put something else in there.
		fs.mkdirAll(objects)
		policy.write[#policy.write + 1] = objects
		options.store = require("lde-build.object-store").new(objects, describeCompiler(options.compiler), { job.outDir, cacheDir })
	end
	sandbox.restrict(policy)
	return tools
end

--- What a command of a build could read that may change: the package, and what it needs of others with a `path`. What was
--- downloaded stays as it is.
---@param package lde.Package
---@param modulesDir string
---@return string[]
local function getChanging(package, modulesDir)
	const found, isKnown = { fs.realpath(package:getDir()) or package:getDir() }, {} ---@type string[], table<string, true>
	---@param from lde.Package
	---@param dependencies table<string, lde.Dependency>
	local function add(from, dependencies)
		for alias, info in pairs(dependencies) do
			const dir = info.path and fs.realpath(path.join(modulesDir, alias))
			if not info.path or not dir or isKnown[alias] then continue end
			isKnown[alias] = true
			found[#found + 1] = dir
			const child = packages.open(path.resolve(from:getDir(), path.normalize(info.path)), info.rockspec)
			if child then add(child, child:getDependencies()) end
		end
	end
	add(package, package:getDependencies())
	add(package, package:getDevDependencies())
	return found
end

---@param package lde.Package
---@param job lde.build.ScriptJob
---@return lde.build.TrackedJob
local function track(package, job)
	const cacheDir = path.normalize(path.join(job.outDir, "..", ".lde-cache", path.basename(job.outDir)))
	const own = { path.normalize(job.outDir), cacheDir } ---@type string[]
	own[#own + 1] = fs.realpath(job.outDir)
	const tracked = {} ---@type table<string, unknown>
	for name, value in pairs(job) do tracked[name] = value end
	tracked.usage = require("lde-build.usage").new(getChanging(package, job.modulesDir), own)
	return tracked --[[@as lde.build.TrackedJob]]
end

--- Runs the build script of a package.
---@param package lde.Package
---@param given lde.build.ScriptJob
---@return boolean isDone
---@return string? err
function script.run(package, given)
	const job = track(package, given)
	const source = fs.read(package:getBuildScriptPath())
	if not source then return false, "Could not read build script: " .. package:getBuildScriptPath() end
	fs.mkdirAll(job.outDir)
	const temporaryDir = path.join(job.outDir, ".lde-tmp")
	fs.mkdirAll(temporaryDir)
	const options = getBuildOptions(package, job, toolchain.getCCBin())
	const instance = require("lde-build.build").new(options)
	const policy = confine(options, job, temporaryDir, origin.of(package) == nil)
	-- Only now, as a link in there may lead to anything. On macOS this process is not locked in, and would follow it.
	const sourceEscape = policy and confinement.findEscape(package:getSrcDir(), policy)
	if sourceEscape then return false, "a link in its source leads out of its directory: " .. sourceEscape end
	local leftover = policy and confinement.findEscape(job.outDir, policy)
	while policy and leftover and fs.delete(leftover) do leftover = confinement.findEscape(job.outDir, policy) end
	if leftover then return false, "it cannot remove a link which leads out of its directory: " .. leftover end
	if fs.isdir(package:getSrcDir()) then fs.copy(package:getSrcDir(), job.outDir) end

	const state = require("lua-sys"):lde():new()
	const isDone, err = pcall(function()
		require("lde-build.guest").run(state --[[@as unknown]] --[[@as lde.build.GuestState]], instance, source, {
			findModule = name -> findModule(job, package:getName(), name),
			show = function(text)
				if job.capture then job.capture:append(text .. "\n") else io.stderr:write(text, "\n") end
			end,
			onTimeout = function()
				os.exit(script.TIMEOUT_CODE)
			end,
		})
	end)
	state:close()
	fs.rmdir(temporaryDir)
	if not isDone then return false, errors.message(err) end
	const escape = policy and confinement.findEscape(job.outDir, policy)
	if escape then return false, "it left a link which leads out of its directory: " .. escape end
	job.usage:write(path.join(job.outDir, script.USAGE_FILE))
	return true
end

return script
