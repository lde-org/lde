const env = require("env")
const fs = require("fs")
const path = require("path")
const install = require("lde-core.install")
const build = require("lde-core.build")
const runPackage = require("lde-core.run.package")
const script = require("lde-core.run.script")
const console = require("lde-core.base.console")

const errorsnippet = require("lde.util.errorsnippet")

const errors = require("lde-core.base.error")
const watchrun = require("lde-core.watch")
const Package = require("lde-core.package")
const runtime = require("lde-core.run.runtime")

-- Falls back to the clean error when no file position can be located.
---@param err string
---@param pkgDir string
---@param knownFile? string # the file being executed
---@param remap? fun(file: string): string? # rewrite the error file (target/<name>/X -> src/X)
local function raiseRunError(err, pkgDir, knownFile, remap)
	if errorsnippet.printRunError(pkgDir, err, knownFile, remap) then
		os.exit(1)
	end
	errors.raise(err)
end

-- --watch restarts the guest state; --hot patches package.loaded instead. Both re-run the entry point on change.
---@param pkg lde.Package?
---@param pkgErr string?
---@param name string?
---@param scriptArgs string[]
---@param mode "hot"|"watch"
---@param hasJitDiagnostics boolean? # tell about trace aborts while it runs
local function runWithWatcher(pkg, pkgErr, name, scriptArgs, mode, hasJitDiagnostics)
	if not pkg then
		if not name or not fs.exists(name) then
			errors.raise(pkgErr or "No script file given")
		end ---@cast name -nil

		local entry = path.resolve(env.cwd(), name)
		local args = { [0] = entry, unpack(scriptArgs) }
		local watchDirs = { { dir = env.cwd(), recursive = true } }
		local entryDir = path.dirname(entry)
		if entryDir ~= env.cwd() then
			watchDirs[#watchDirs + 1] = { dir = entryDir, recursive = false }
		end

		watchrun.run({
			mode = mode,
			entry = entry,
			entryLabel = path.basename(entry),
			args = args,
			watchDirs = watchDirs,
			onError = function(err)
				return errorsnippet.printRunError(env.cwd(), err, entry)
			end,
			createState = function()
				local st, g, cleanup = runtime.createState({ args = args, cwd = env.cwd() })
				if hasJitDiagnostics then require("lde-core.run.profiling").watchAborts(st) end
				return st, g, cleanup
			end,
		})
		return
	end

	install.dependencies(pkg)
	build.run(pkg)

	const config = pkg:readConfig()
	if name and config.scripts and config.scripts[name] then
		if mode == "hot" then
			errors.raise(("--hot only applies to Lua entry points, not shell scripts ('%s')"):format(name))
		end

		-- --watch can still re-run shell scripts: they're child processes, so the in-process driver's state/hook machinery doesn't apply.
		local watchDir = pkg:getSrcDir()
		const watcher = fs.watch(watchDir, function() end, { recursive = true })
		if not watcher then
			errors.raise(("Failed to watch: %s"):format(watchDir))
		end

		console.info("Watching " .. console.path(watchDir))
		while true do
			local ok, err = script.run(pkg, name, nil, scriptArgs)
			if not ok then
				console.error(err or "The script failed")
			end
			watcher.wait()
			console.info("Restarting")
		end
	end

	local entry
	if name then
		entry = path.resolve(pkg:getDir(), name)
	else
		if not config.bin and not fs.exists(path.join(pkg:getTargetDir(), "init.lua")) then
			errors.raise("Package '" .. (config.name or "?")
				.. "' has no runnable entry point (no bin defined — it may be a library)")
		end

		entry = config.bin
			and path.join(pkg:getTargetDir(), (config.bin:gsub("%.tl$", ".lua")))
			or path.join(pkg:getTargetDir(), "init.lua")
	end

	local args = { [0] = entry, unpack(scriptArgs) }
	local srcDir = pkg:getSrcDir()
	local sep = path.separator

	-- target/<name>/X errors display as src/X, matching plain `lde run`.
	local remap = function(file)
		local targetPrefix = pkg:getTargetDir() .. path.separator
		if file:sub(1, #targetPrefix) == targetPrefix then
			local mapped = path.join(srcDir, file:sub(#targetPrefix + 1))
			if fs.exists(mapped) then return mapped end
		end
		return nil
	end

	watchrun.run({
		mode = mode,
		entry = entry,
		-- Editing src/init.lua re-runs the whole package: report it as the package, not a module (it has no require() path).
		entryLabel = name ? path.basename(entry) : config.name,
		args = args,
		watchDirs = { { dir = srcDir, recursive = true } },
		srcPrefix = srcDir .. sep,
		targetPrefix = pkg:getTargetDir() .. sep,
		onError = function(err)
			return errorsnippet.printRunError(pkg:getDir(), err, entry, remap)
		end,
		-- Rebuild before each hot reload so target/ picks up the change (the stamp check makes it a no-op when unchanged).
		preReload = mode == "hot" ? function()
			local ok, err = pcall(build.run, pkg)
			if not ok then
				console.error("The build failed: " .. errors.message(err))
			end
			return ok
		end : nil,
		createState = function()
			build.run(pkg)
			install.dependencies(pkg)
			local st, g, cleanup = runPackage.createState(pkg, { args = args, cwd = pkg:getDir() })
			if hasJitDiagnostics then require("lde-core.run.profiling").watchAborts(st) end
			return st, g, cleanup
		end,
	})
end

--- A file which has a name by default, for when only the flag is given.
---@param args clap.Args
---@param name string
---@param default string
---@return string?
local function fileOption(args, name, default)
	return args:option(name) or (args:flag(name) and default or nil)
end

---@param args clap.Args
---@return lde.ProfilingOptions? profiling # nothing if none of it was asked for
---@return boolean isSampling # whether it is more than JIT diagnostics
local function profilingOptions(args)
	---@type lde.ProfilingOptions
	const options = {
		cpu = args:flag("profile"),
		flamegraph = fileOption(args, "flamegraph", "profile.html"),
		json = fileOption(args, "json", "profile.json"),
		memoryGraph = fileOption(args, "memgraph", "memory.html"),
		memory = args:flag("memprof"),
		jit = args:flag("jit"),
	}
	if options.memoryGraph then options.memory = true end
	const isSampling = options.cpu or options.memory or options.flamegraph ~= nil or options.json ~= nil
	return (isSampling or options.jit) and options or nil, isSampling
end

---@param args clap.Args
local function run(args)
	local pkg, pkgErr = Package.open()

	local scriptArgs ---@type string[]
	local name = nil ---@type string?
	const hot = args:flag("hot")
	local watch = args:flag("watch")
	const profiling, isSampling = profilingOptions(args)

	const target, port = args:option("target"), args:option("port")
	if target then
		if target ~= "web" then
			errors.raise("Cannot run a program for " .. target .. " here. Only web can be run: `lde run --target web`.")
		elseif hot or profiling then
			errors.raise("--target web cannot be combined with --hot, --jit or the profilers")
		elseif not pkg then
			errors.raise(pkgErr)
		end ---@cast pkg -nil
		const number = port and tonumber(port) or nil
		if port and (not number or number < 1 or number > 65535 or number % 1 ~= 0) then
			errors.raise("Not a port: " .. port)
		end
		require("lde.commands.run-web")(pkg, { port = number, watch = watch }) -- Until it is interrupted.
	elseif port then
		errors.raise("--port is for the web server of --target web")
	end

	if (hot or watch) and isSampling then
		errors.raise("--profile/--flamegraph/--json/--memprof/--memgraph cannot be combined with --hot or --watch")
	end

	const isDash, dashPos = args:flag("")
	if isDash then
		if dashPos ~= 0 then
			name = args:pop()
			scriptArgs = args:drain(dashPos)
		else
			-- -- was first: drain from 1, not 0, which would leave a nil hole at index 1.
			scriptArgs = args:drain(1)
		end
	else
		name = args:pop()
		scriptArgs = args:drain()
	end

	if hot or watch then
		runWithWatcher(pkg, pkgErr, name, scriptArgs, hot and "hot" or "watch", profiling and profiling.jit)
		return
	end

	if not pkg then
		if name and fs.exists(name) then
			local ok, err = runtime.executeFile(name, {
				args = scriptArgs,
				cwd = env.cwd(),
				profiling = profiling,
			})

			if not ok then
				raiseRunError(err or "Script exited with a non-zero exit code", env.cwd(), path.resolve(env.cwd(), name))
			end

			return
		end

		errors.raise(pkgErr or "No script file given")
	end ---@cast pkg -nil

	install.dependencies(pkg)
	build.run(pkg)

	const scripts = pkg:readConfig().scripts
	local ok, err
	if name and scripts and scripts[name] then
		ok, err = script.run(pkg, name, nil, scriptArgs)
		if not ok then
			errors.raise(err or "Script exited with a non-zero exit code")
		end
	else
		-- Map the built entry (target/<name>/X) back to its source (src/X) so the snippet points at what the user wrote.
		local targetPrefix = pkg:getTargetDir() .. path.separator
		local srcDir = pkg:getSrcDir()
		local remap = function(file)
			if file:sub(1, #targetPrefix) == targetPrefix then
				local mapped = path.join(srcDir, file:sub(#targetPrefix + 1))
				if fs.exists(mapped) then return mapped end
			end
			return nil
		end
		if name and not fs.exists(name) then
			errors.raise("There is no script and no file named '" .. name .. "'", {
				hint = "Scripts are in \"scripts\" of lde.json. Without a name the program itself runs.",
			})
		end
		ok, err = runPackage.file(pkg, name, { args = scriptArgs, profiling = profiling })
		if not ok then
			raiseRunError(err or "Script exited with a non-zero exit code", pkg:getDir(), nil, remap)
		end
	end
end

return run
