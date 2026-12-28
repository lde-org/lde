--- `lde run --watch` and `--hot`: runs again after each change, as a new process or in the same Lua state.
const env = require("env")
const fs = require("fs")
const path = require("path")

const build = require("lde-core.build")
const consent = require("lde-core.base.consent")
const console = require("lde-core.base.console")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const errorsnippet = require("lde.util.errorsnippet")
const restart = require("lde-core.watch.restart")
const runHot = require("lde-core.watch")

const watch = {}

---@param err string
---@param source { dir: string, file: string, pkg: lde.Package? }
local function showError(err, source)
	if not errorsnippet.printRunError(err, source) then console.error(err) end
end

--- Tells about code that cannot be compiled, if that was asked for.
---@param state lua.State
---@param request lde.run.Request
local function diagnose(state, request)
	if request.profiling?.jit then require("lde-core.run.profiling").watchAborts(state) end
end

--- How lde runs the same without `--watch`.
---@param request lde.run.Request
---@return string[] args
---@return table<string, string> variables
local function describe(request)
	const args = dirs.getDir() ~= dirs.getUserDir() and { "--tree", dirs.getDir(), "run" } or { "run" } ---@type string[]
	if request.profiling?.jit then args[#args + 1] = "--jit" end
	args[#args + 1] = request.name
	args[#args + 1] = "--"
	for _, arg in ipairs(request.args) do args[#args + 1] = arg end
	return args, consent.isTrustingAll and { LDE_TRUST = "1" } or {}
end

---@param pkg lde.Package
---@return boolean
local function rebuild(pkg)
	const isDone, err = pcall(build.run, pkg)
	if not isDone then console.error("The build failed: " .. errors.message(err)) end
	return isDone
end

---@param name string
---@param request lde.run.Request
function watch.file(name, request)
	const cwd = env.cwd()
	const entry = path.resolve(cwd, name)
	const args = { [0] = entry, unpack(request.args) }
	const watchDirs = { { dir = cwd, recursive = true } }
	const entryDir = path.dirname(entry)
	if entryDir ~= cwd then watchDirs[2] = { dir = entryDir, recursive = false } end
	if request.mode == "watch" then
		const words, variables = describe(request)
		-- The directory also has what the program writes itself, like a log, and it would run again forever.
		restart({
			args = words, variables = variables, dirs = watchDirs,
			matters = file -> file:find("%.lua$") ~= nil or file:find("%.tl$") ~= nil,
		})
	end

	runHot({
		entry = entry,
		entryLabel = path.basename(entry),
		args = args,
		watchDirs = watchDirs,
		onError = err -> showError(err, { dir = cwd, file = entry }),
		createState = function()
			const state, globals, cleanup = require("lde-core.run.runtime").createState({ args = args, cwd = cwd })
			diagnose(state, request)
			return state, globals, cleanup
		end,
	})
end

--- The file of the program, as it is after the build.
---@param pkg lde.Package
---@param name string?
---@return string
local function entryOf(pkg, name)
	if name then return path.resolve(pkg:getDir(), name) end
	const config = pkg:readConfig()
	const entry = path.join(pkg:getTargetDir(), (config.bin or "init.lua"):gsub("%.tl$", ".lua") .. "")
	if not config.bin and not fs.exists(entry) then
		errors.raise("Package '" .. config.name .. "' has no runnable entry point (no bin defined — it may be a library)")
	end
	return entry
end

---@param pkg lde.Package
---@param request lde.run.Request
---@param isScript boolean # Of lde.json.
function watch.package(pkg, request, isScript)
	const srcDir = pkg:getSrcDir()
	const watchDirs = { { dir = srcDir, recursive = true } }
	if request.mode == "watch" then
		const words, variables = describe(request)
		restart({ args = words, variables = variables, dirs = watchDirs, matters = || -> true, rebuild = || -> rebuild(pkg) })
	elseif isScript then
		errors.raise(("--hot only applies to Lua entry points, not shell scripts ('%s')"):format(request.name or ""))
	end

	const entry = entryOf(pkg, request.name)
	const args = { [0] = entry, unpack(request.args) }
	runHot({
		entry = entry,
		entryLabel = request.name and path.basename(entry) or pkg:getName(),
		args = args,
		watchDirs = watchDirs,
		sourceDir = srcDir,
		targetDir = pkg:getTargetDir(),
		onError = err -> showError(err, { dir = pkg:getDir(), file = entry, pkg = pkg }),
		rebuild = || -> rebuild(pkg),
		createState = function()
			const state, globals, cleanup = require("lde-core.run.package").createState(pkg, { args = args, cwd = pkg:getDir() })
			diagnose(state, request)
			return state, globals, cleanup
		end,
	})
end

return watch
