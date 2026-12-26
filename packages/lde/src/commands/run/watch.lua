--- `lde run --watch` and `--hot`: runs again after each change, in a new Lua state or in the same one.
const env = require("env")
const fs = require("fs")
const path = require("path")

const build = require("lde-core.build")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const errorsnippet = require("lde.util.errorsnippet")
const runWatched = require("lde-core.watch")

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

---@param name string
---@param request lde.run.Request
function watch.file(name, request)
	const cwd = env.cwd()
	const entry = path.resolve(cwd, name)
	const args = { [0] = entry, unpack(request.args) }
	const watchDirs = { { dir = cwd, recursive = true } }
	const entryDir = path.dirname(entry)
	if entryDir ~= cwd then watchDirs[2] = { dir = entryDir, recursive = false } end

	runWatched({
		isHot = request.mode == "hot",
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

--- A script is a process of its own, so there is no state to keep.
---@param pkg lde.Package
---@param name string
---@param request lde.run.Request
function watch.script(pkg, name, request)
	if request.mode == "hot" then
		errors.raise(("--hot only applies to Lua entry points, not shell scripts ('%s')"):format(name))
	end
	const dir = pkg:getSrcDir()
	const watcher = fs.watch(dir, function() end, { recursive = true })
	if not watcher then errors.raise("Failed to watch: " .. dir) end ---@cast watcher -nil

	console.info("Watching " .. console.path(dir))
	while true do
		const isDone, err = require("lde-core.run.script").run(pkg, name, nil, request.args)
		if not isDone then console.error(err or "The script failed") end
		watcher.wait()
		console.info("Restarting")
	end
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
function watch.package(pkg, request)
	const entry, srcDir = entryOf(pkg, request.name), pkg:getSrcDir()
	const args = { [0] = entry, unpack(request.args) }

	--- A broken build leaves the program as it is.
	---@return boolean
	local function rebuild()
		const isDone, err = pcall(build.run, pkg)
		if not isDone then console.error("The build failed: " .. errors.message(err)) end
		return isDone
	end

	runWatched({
		isHot = request.mode == "hot",
		entry = entry,
		entryLabel = request.name and path.basename(entry) or pkg:getName(),
		args = args,
		watchDirs = { { dir = srcDir, recursive = true } },
		sourceDir = srcDir,
		targetDir = pkg:getTargetDir(),
		onError = err -> showError(err, { dir = pkg:getDir(), file = entry, pkg = pkg }),
		rebuild = rebuild,
		createState = function()
			const state, globals, cleanup = require("lde-core.run.package").createState(pkg, { args = args, cwd = pkg:getDir() })
			diagnose(state, request)
			return state, globals, cleanup
		end,
	})
end

return watch
