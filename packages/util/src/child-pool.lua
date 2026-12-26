--- Runs lde itself for each of some items, several at once. Each process writes a JSON file with its results, and
--- has a temporary directory of its own, so that they do not get in each other's way.
const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")
const process = require("process")
const system = require("util.system")
const temporary = require("util.temporary")

const POLL_MILLISECONDS = 2

const childPool = { sleep = system.sleep }

--- What became of a process.
---@class lde.childPool.Ended
---@field results table<string, unknown>? # What it wrote. Nothing after a crash.
---@field error string? # Why there are no results.
---@field output string

---@class lde.childPool.Options<T>
---@field items T[]
---@field jobs integer
---@field arguments fun(item: T, resultsFile: string): string[]
---@field onEnd fun(item: T, ended: lde.childPool.Ended)
---@field onTick (fun())? # Called while waiting.

---@class lde.childPool.Running<T>
---@field item T
---@field child process.Child?
---@field error string? # Why there is no child.
---@field directory string # For temporary files. The results are beside it.

---@param file string
---@return table<string, unknown>?
local function readResults(file)
	const isDone, results = pcall(|| -> json.decode(fs.read(file) or ""):unpack())
	return isDone and type(results) == "table" and results or nil
end

---@param running lde.childPool.Running<unknown>
---@return lde.childPool.Ended
local function waitFor(running)
	const child = running.child
	if not child then
		return { output = "", error = "the test process could not be started: " .. (running.error or "unknown error") }
	end
	const exitCode, stdout, stderr = child:wait()
	const results = readResults(running.directory .. ".json")
	temporary.remove(running.directory)
	return {
		results = results,
		-- After a crash or an os.exit the exit code may be all there is.
		error = not results and "the test process ended early with exit code " .. tostring(exitCode) or nil,
		output = (stdout or "") .. (stderr or ""),
	}
end

--- Returns when all of them have ended.
---@generic T
---@param options lde.childPool.Options<T>
function childPool.run(options)
	const executable = assert(env.execPath(), "no executable path")
	const items = options.items
	const scratch = temporary.make()
	const running = {} ---@type lde.childPool.Running<T>[]
	local started = 0

	local function start()
		started += 1
		const item = items[started]
		const directory = path.join(scratch, tostring(started))
		fs.mkdir(directory)
		const child, err = process.spawn(executable, options.arguments(item, directory .. ".json"), {
			-- Nobody could tell which of them reads the terminal.
			stdin = "", stdout = "pipe", stderr = "pipe",
			env = temporary.variables(directory),
		})
		running[#running + 1] = { item = item, child = child, error = err, directory = directory }
	end

	while started < #items or #running > 0 do
		while started < #items and #running < options.jobs do start() end
		local hasEnded = false
		for index = #running, 1, -1 do
			const entry = running[index]
			if not entry.child or entry.child:poll() then
				hasEnded = true
				table.remove(running, index)
				options.onEnd(entry.item, waitFor(entry))
			end
		end
		if options.onTick then options.onTick() end
		if not hasEnded then system.sleep(POLL_MILLISECONDS) end
	end
	temporary.remove(scratch)
end

return childPool
