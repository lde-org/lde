--- Runs the build.lua of a package, in a Lua state of its own.
const env = require("env")
const fs = require("fs")
const path = require("path")

const confinement = require("lde-core.build.confinement")
const errors = require("lde-core.base.error")
const link = require("lde-core.build.link")
const packages = require("lde-core.package")
const featureFlags = require("lde-core.package.features")
const sandbox = require("lde-core.sandbox")
const toolchain = require("lde-core.native.toolchain")

const script = {}

--- With which a worker ends whose script took too long.
script.TIMEOUT_CODE = 90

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
---@return string[]
function script.getReadable(dependencies, modulesDir, isOwn)
	const found, isKnown = {}, {} ---@type string[], table<string, true>
	if isOwn then
		for entry in fs.readdir(modulesDir) or || -> nil do
			if entry.name:sub(1, 1) ~= "." then found[#found + 1] = locate(modulesDir, entry.name) end
		end
		return found
	end

	---@param alias string
	---@param dir string
	local function add(alias, dir)
		if isKnown[alias] then return end
		isKnown[alias] = true
		found[#found + 1] = dir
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

--- What a build script may need the user for, as far as its text tells. What it hides is found out when it does it.
---@param package lde.Package
---@return lde.build.Action[]
function script.findActions(package)
	const source = fs.read(package:getBuildScriptPath()) or ""
	const actions = {} ---@type lde.build.Action[]
	-- Called, or handed to `pcall`. The name of a file, like "init.lua", is neither.
	---@param method string
	const calls = method -> source:find(":%s*" .. method .. "%s*[(\"'%[{]") ~= nil or source:find("%.%s*" .. method .. "%s*[,(]") ~= nil
	if calls("cc") then actions[#actions + 1] = "cc" end
	if calls("sh") or calls("lua") then actions[#actions + 1] = "sh" end
	for name in source:gmatch("[:.]%s*env%s*%(%s*[\"']([%w_]+)[\"']") do
		if not confinement.isHarmless(name) and env.var(name) then actions[#actions + 1] = "env:" .. name end
	end
	return actions
end

---@class lde.build.ScriptJob
---@field outDir string
---@field modulesDir string
---@field dependencies table<string, string> # See `getDependencyDirs`.
---@field readable string[] # See `getReadable`.
---@field isAllowed fun(action: lde.build.Action): boolean
---@field onForbidden fun(action: lde.build.Action): never # Something was tried that was not asked for before.
---@field capture lde.buildLog.Capture? # Gets what the script prints, instead of the terminal.
---@field executable string? # An lde to lock things in with.

--- A module of the package or of one of its dependencies, as text.
---@param job lde.build.ScriptJob
---@param ownName string
---@param name string
---@return string? source
---@return string? file
local function findModule(job, ownName, name)
	if type(name) ~= "string" or name:find("[/\\%z]") then return nil end
	const alias, rest = name:match("^([^.]+)%.?(.*)$")
	const dir = alias == ownName and job.outDir or alias and job.dependencies[alias]
	if not dir then return nil end
	const base = rest == "" and dir or path.join(dir, ((rest or ""):gsub("%.", path.separator)))
	for _, file in ipairs({ base .. ".lua", path.join(base, "init.lua") }) do
		const real = fs.isfile(file) and fs.realpath(file)
		const root = (fs.realpath(dir) or dir) .. path.separator
		if real and real:sub(1, #root) == root then return fs.read(file), file end
	end
	return nil
end

--- Keeps what a function returned first.
---@generic T
---@param make fun(): T
---@return fun(): T
local function once(make)
	return require("util").lazy(make)
end

---@param package lde.Package
---@param job lde.build.ScriptJob
---@param compiler string
---@return lde.build.Options
local function getBuildOptions(package, job, compiler)
	const target, config = toolchain.getTarget(), package:readConfig()
	return {
		manifest = {
			name = config.name, version = config.version or "0.0.0",
			description = config.description, license = config.license, authors = config.authors or {},
		},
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
		getLuajitDir = once(|| -> require("lde-core.native.builder").getLuajitDir(target, compiler)),
		ensureWasm = target?.kind == "web" and once(|| -> require("lde-core.native.wasmcc").ensure()) or nil,
		request = function(action)
			if not job.isAllowed(action) then job.onForbidden(action) end
		end,
		getVariable = function(name)
			const value = env.var(name)
			if name == "CC" then return toolchain.getCCCommand() end
			if value == nil or confinement.isHarmless(name) or job.isAllowed("env:" .. name) then return value end
			error("lde did not ask whether the variable " .. name .. " may be read. Write its name into the call: build:env(\"" .. name .. "\")", 0)
		end,
		getCommit = once(function()
			const repository = require("lde-core.fetch.git-repository").openEnclosingRepo(package:getDir())
			return repository and repository:revparse("HEAD") or nil
		end),
	}
end

--- Everything a build needs from outside of what it may use, before it is locked in.
---@param options lde.build.Options
---@param source string
---@param job lde.build.ScriptJob
local function prepare(options, source, job)
	if source:find("[:.]%s*commit%s*%(") then pcall(options.getCommit) end
	if not job.isAllowed("cc") or not source:find("cc", 1, true) then return end
	options.getLuajitDir()
	if options.ensureWasm then options.ensureWasm() end
end

--- Locks this process in, if it is one of its own, and what it starts.
---@param options lde.build.Options
---@param job lde.build.ScriptJob
---@param temporaryDir string
---@return lde.sandbox.Policy?
local function confine(options, job, temporaryDir)
	const executable = job.executable
	options.variables = { CC = toolchain.getCCCommand(), MAKE = toolchain.getMakeBin(), LDE_OUTPUT_DIR = job.outDir }
	if not executable or not sandbox.isSupported() then return nil end
	const tools = confinement.forTools({
		packageDir = options.packageDir, outDir = job.outDir, temporaryDir = temporaryDir, executable = executable, readable = job.readable,
		cacheDir = path.normalize(path.join(job.outDir, "..", ".lde-cache", path.basename(job.outDir))),
	}, options.variables)
	options.wrap = function(program, args) return sandbox.wrap(executable, tools, program, args) end
	sandbox.restrict(confinement.forWorker(tools, executable, require("lde-core.build.log").pathFor(job.outDir)))
	return tools
end

--- Runs the build script of a package.
---@param package lde.Package
---@param job lde.build.ScriptJob
---@return boolean isDone
---@return string? err
function script.run(package, job)
	const source = fs.read(package:getBuildScriptPath())
	if not source then return false, "Could not read build script: " .. package:getBuildScriptPath() end
	fs.mkdirAll(job.outDir)
	const temporaryDir = path.join(job.outDir, ".lde-tmp")
	fs.mkdirAll(temporaryDir)
	const options = getBuildOptions(package, job, toolchain.getCCBin())
	const isReady, notReady = pcall(prepare, options, source, job)
	if not isReady then return false, errors.message(notReady) end
	const instance = require("lde-build.build").new(options)
	const policy = confine(options, job, temporaryDir)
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
				if job.capture then job.capture:append(text .. "\n") else print(text) end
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
	return true
end

return script
