const env = require("env")
const fs = require("fs")
const path = require("path")

const candidates = require("lde.cli.candidates")
const errors = require("lde-core.base.error")
const errorsnippet = require("lde.util.errorsnippet")
const Package = require("lde-core.package")
const project = require("lde.util.project")

---@class lde.run.Request
---@field name string? # Of a script, or a file. Without one, the program itself runs.
---@field args string[] # For the program.
---@field mode ("hot" | "watch")?
---@field profiling lde.ProfilingOptions?

--- An option whose file has a name by default, for when only the option is given.
---@param args clap.Args
---@param name string
---@param default string
---@return string?
local function takeFile(args, name, default)
	return args:option(name) or args:flag(name) and default or nil
end

---@param args clap.Args
---@return lde.ProfilingOptions? profiling # Nothing if none of it was asked for.
---@return boolean isSampling # Whether it is more than JIT diagnostics.
local function takeProfiling(args)
	const options = {
		-- The ones without a file first, or `--json --memprof` would write to a file called --memprof.
		cpu = args:flag("profile"),
		memory = args:flag("memprof"),
		jit = args:flag("jit"),
		flamegraph = takeFile(args, "flamegraph", "profile.html"),
		json = takeFile(args, "json", "profile.json"),
		memoryGraph = takeFile(args, "memgraph", "memory.html"),
	} ---@type lde.ProfilingOptions
	if options.memoryGraph then options.memory = true end
	const isSampling = options.cpu or options.memory or options.flamegraph ~= nil or options.json ~= nil
	return (isSampling or options.jit) and options or nil, isSampling == true
end

---@param args clap.Args
---@return string? name
---@return string[] programArgs
local function takeProgram(args)
	const hasDash, dashAt = args:flag("")
	if not hasDash then
		const name = args:pop()
		return name, args:drain()
	end
	if dashAt == 0 then return nil, args:drain() end
	const name = args:pop()
	return name, args:drain(dashAt)
end

---@param text string
---@return integer
local function parsePort(text)
	const port = tonumber(text)
	if not port or port < 1 or port > 65535 or port % 1 ~= 0 then errors.raise("Not a port: " .. text) end ---@cast port -nil
	return port
end

--- Runs a file which belongs to no package.
---@param request lde.run.Request
---@param openError string? # Why there is no package.
local function runFile(request, openError)
	const name = request.name
	if not name or not fs.exists(name) then errors.raise(openError) end ---@cast name -nil
	if request.mode then return require("lde.commands.run.watch").file(name, request) end
	const cwd = env.cwd()
	const isDone, err = require("lde-core.run.runtime").executeFile(name, {
		args = request.args, cwd = cwd, profiling = request.profiling,
	})
	if not isDone then errorsnippet.raise(err, { dir = cwd, file = path.resolve(cwd, name) }) end
end

---@param pkg lde.Package
---@param request lde.run.Request
local function runPackage(pkg, request)
	project.prepare(pkg)
	const name = request.name
	const isScript = name ~= nil and (pkg:readConfig().scripts or {})[name] ~= nil
	if name and isScript then
		if request.mode then require("lde.commands.run.watch").script(pkg, name, request) end
		const isDone, err = require("lde-core.run.script").run(pkg, name, nil, request.args)
		if not isDone then errors.raise(err) end
		return
	end
	if request.mode then return require("lde.commands.run.watch").package(pkg, request) end
	if name and not fs.exists(name) then
		errors.raise("There is no script and no file named '" .. name .. "'", {
			hint = "Scripts are in \"scripts\" of lde.json. Without a name the program itself runs.",
		})
	end
	const options = { args = request.args, profiling = request.profiling }
	const isDone, err = require("lde-core.run.package").file(pkg, name, options)
	if not isDone then errorsnippet.raise(err, { dir = pkg:getDir(), pkg = pkg }) end
end

---@param args clap.Args
local function run(args)
	const isHot, isWatched = args:flag("hot"), args:flag("watch")
	const profiling, isSampling = takeProfiling(args)
	const target, port = args:option("target"), args:option("port")
	const pkg, openError = Package.open()

	if target then
		if target ~= "web" then
			errors.raise("Cannot run a program for " .. target .. " here. Only web can be run: `lde run --target web`.")
		elseif isHot or profiling then
			errors.raise("--target web cannot be combined with --hot, --jit or the profilers")
		elseif not pkg then
			errors.raise(openError)
		end ---@cast pkg -nil
		require("lde.web.app")(pkg, { port = port and parsePort(port) or nil, isWatched = isWatched })
	end
	if port then errors.raise("--port is for the web server of --target web") end
	if (isHot or isWatched) and isSampling then
		errors.raise("--profile/--flamegraph/--json/--memprof/--memgraph cannot be combined with --hot or --watch")
	end

	const name, programArgs = takeProgram(args)
	const mode = isHot and "hot" or isWatched and "watch" or nil
	const request = { name = name, args = programArgs, mode = mode, profiling = profiling } ---@type lde.run.Request
	if pkg then runPackage(pkg, request) else runFile(request, openError) end
end

---@type lde.Command
return {
	name = "run",
	usage = "lde run [--target web] [<script>] [-- <args>...]",
	summary = "Run the project, a script or a file",
	description = "Run the project's entry point (src/init.lua or bin), a named script from lde.json, or a Lua file.",
	arguments = "<script>  Entry point, script name, or path to a Lua file. Args after -- are passed to the script.",
	options = {
		{ name = "--hot", text = "Hot-reload: patch require() caches and re-run in the same state (exposes package.hot)" },
		{ name = "--watch", text = "Re-run on file changes (fresh state each run)" },
		{
			name = "--target", value = "target", choices = { "web" },
			text = "Only web: build the project for browsers and serve it on this machine. With --watch, open pages load again after a change",
		},
		{
			name = "--port", value = "port",
			text = "With --target web: the port to serve on (default: 8080, or the next free one)",
		},
		{ name = "--profile", text = "Print a flat call profile on exit" },
		{ name = "--flamegraph", value = "file", text = "Also write a flamegraph HTML file (default: profile.html)" },
		{ name = "--json", value = "file", text = "Also write the profile data as JSON (default: profile.json)" },
		{ name = "--memprof", text = "Report allocation sites, leak suspects and retained memory" },
		{
			name = "--memgraph", value = "file",
			text = "Also write an HTML graph of memory over time (default: memory.html)",
		},
		{
			name = "--jit",
			text = "JIT diagnostics: report trace aborts (code that could not be JIT-compiled) with source locations and reasons, plus a summary on exit",
		},
	},
	---@param current string
	---@return string[]
	complete = function(current)
		const words = candidates.scripts()
		for _, file in ipairs(candidates.files(current)) do words[#words + 1] = file end
		return words
	end,
	run = run,
}
