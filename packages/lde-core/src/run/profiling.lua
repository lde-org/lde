--- Runs a program under the profilers that were asked for, then tells the user and writes the files.
--- Loaded only when there is something to profile.
const ansi = require("ansi")
const env = require("env")
const fs = require("fs")
const prof = require("prof")
const console = require("lde-core.base.console")
const highlight = require("lde-core.base.highlight")
const verbosity = require("lde-core.base.verbosity")

const profiling = {}

---@class lde.ProfilingOptions
---@field cpu boolean? # Print where the time went.
---@field flamegraph string? # File for an HTML page of the CPU time by call stack.
---@field json string? # File for what was sampled.
---@field memory boolean? # Print allocation sites, leak suspects and what was still there at the end.
---@field memoryGraph string? # File for an HTML page of the memory over time.
---@field jit boolean? # Print which code could not be compiled, and why.

--- Programs run from target/<name>/, which is made of src/. Those of other packages keep their name.
local ownName = nil ---@type string?

---@param location string
---@return string
local function shorten(location)
	return (location:gsub("^target([/\\])([^/\\]+)[/\\]", |separator, name| -> (name == ownName and "src" or name) .. separator))
end

---@param site prof.AbortSite
local function printAbort(site)
	print(("%s: %s at %s:%d - %s"):format(ansi.colorize("yellow", "jit"), ansi.colorize("red", "aborted"),
		shorten(console.path(site.file)), site.line, ansi.colorize("yellow", site.reason)))
end

--- Tells about code that could not be compiled while the program runs, without a summary at the end.
---@param state lua.State
function profiling.watchAborts(state)
	prof.start(state, { jit = true, onAbort = printAbort })
end

---@param what string
---@param file string
---@param content string?
---@param err string?
local function save(what, file, content, err)
	if content and not fs.write(file, content) then content, err = nil, "failed to write " .. file end
	if content then
		console.success(what .. " written to " .. console.path(file))
	elseif not verbosity.isQuiet then
		console.warning("No " .. what:lower() .. ": " .. (err or "unknown error"))
	end
end

---@param profile prof.Profile
---@param title string?
---@param options lde.ProfilingOptions
local function show(profile, title, options)
	if not verbosity.isQuiet then
		io.write(prof.report(profile, {
			cpu = options.cpu == true,
			memory = options.memory == true,
			style = ansi.colorize,
			highlight = highlight,
			shorten = shorten,
		}))
	end
	if options.memoryGraph then
		save("Memory graph", options.memoryGraph, prof.memoryGraph(profile, title, { shorten = shorten }))
	end
	if options.flamegraph then save("Flamegraph", options.flamegraph, prof.flamegraph(profile, title, { shorten = shorten })) end
	if options.json then save("Profile", options.json, prof.toJson(profile)) end
end

--- Files are asked for by name, so they are written even while lde is quiet.
---@param state lua.State
---@param source string
---@param chunkName string
---@param args string[]
---@param cwd string?
---@param options lde.ProfilingOptions
---@return boolean ok
---@return unknown result # What the program returned, or the error.
function profiling.run(state, source, chunkName, args, cwd, options)
	ownName = chunkName:match("[/\\]target[/\\]([^/\\]+)[/\\]")
	-- Before the session starts, so that the program's own bytecode is not counted.
	const chunk, compileError = prof.compile(state, source, chunkName)
	const session, startError = prof.start(state, {
		cpu = options.cpu or options.flamegraph ~= nil or options.json ~= nil,
		memory = options.memory or options.memoryGraph ~= nil,
		jit = options.jit,
		cwd = cwd or env.cwd(),
		guestModule = "lde.memprof",
		onAbort = printAbort,
	})
	if not session then return false, "Failed to start the profiler: " .. (startError or "unknown error") end

	local function finish()
		const profile, stopError = session:stop()
		if profile then
			show(profile, chunkName:match("[^/\\]+$"), options)
		else
			console.warning("Failed to read the profile: " .. (stopError or "unknown error"))
		end
	end
	-- Most tools end like this, and nothing after it would run.
	const library = state:globals().os --[[@as { exit: fun(code: integer | boolean | nil) }]]
	library.exit = function(code)
		finish()
		io.flush()
		os.exit(code)
	end

	local isDone, result = false, compileError ---@type boolean, unknown
	if chunk then isDone, result = pcall(chunk.eval, chunk, unpack(args)) end
	finish()
	return isDone, result
end

return profiling
