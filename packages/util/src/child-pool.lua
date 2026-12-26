--- Runs lde once for each of several items, some at the same time. Each child writes what it found out to a JSON
--- file. What it prints is not shown, but handed to the caller.
const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")
const process = require("process")

const system = require("util.system")

---@class lde.childPool.Options<T, R>
---@field items T[]
---@field jobs integer
---@field pollMs number
---@field prefix string # Of the name of a temporary directory.
---@field argvFor fun(item: T, resultFile: string): string[]
---@field spawnErrorResult fun(item: T, err: string?): R # The result of a child that could not be started.
---@field tick fun()? # Called while waiting.
---@field onDone fun(item: T, result: R?, output: string, exitCode: number?) # Without a result if the child left none.

---@class lde.childPool.Entry<T, R>
---@field item T
---@field child process.Child?
---@field resultFile string
---@field result R?

const childPool = {}

---@generic T, R
---@param options lde.childPool.Options<T, R>
---@param item T
---@param resultFile string
---@return lde.childPool.Entry<T, R>
local function start(options, item, resultFile)
	const child, err = process.spawn(assert(env.execPath(), "no executable path"), options.argvFor(item, resultFile),
		{ stdout = "pipe", stderr = "pipe" })
	return {
		item = item, child = child, resultFile = resultFile,
		result = not child and options.spawnErrorResult(item, err) or nil,
	}
end

---@param file string
---@return unknown
local function readResult(file)
	const content = fs.read(file)
	if not content then return nil end
	const isDecoded, result = pcall(json.decode, content)
	return isDecoded and type(result) == "table" and result or nil
end

---@generic T, R
---@param options lde.childPool.Options<T, R>
---@param entry lde.childPool.Entry<T, R>
---@return boolean isDone
local function finish(options, entry)
	const child = entry.child
	if not child then
		options.onDone(entry.item, entry.result, "", nil)
		return true
	end
	const exitCode = child:poll()
	if exitCode == nil then return false end
	const _, stdout, stderr = child:wait()
	options.onDone(entry.item, readResult(entry.resultFile) --[[@as R?]], (stdout or "") .. (stderr or ""), exitCode)
	return true
end

---@generic T, R
---@param options lde.childPool.Options<T, R>
function childPool.run(options)
	const scratch = path.join(env.tmpdir(), options.prefix .. "-" .. system.uniqueSuffix())
	fs.mkdirAll(scratch)

	const running = {} ---@type lde.childPool.Entry<T, R>[]
	local started = 0
	repeat
		while started < #options.items and #running < options.jobs do
			started += 1
			running[#running + 1] = start(options, options.items[started], path.join(scratch, started .. ".json"))
		end
		local hasFinished = false
		for index = #running, 1, -1 do
			if finish(options, running[index]) then
				table.remove(running, index)
				hasFinished = true
			end
		end
		if not hasFinished and #running > 0 then
			if options.tick then options.tick() end
			system.sleep(options.pollMs)
		end
	until #running == 0 and started == #options.items

	fs.rmdir(scratch)
end

return childPool
