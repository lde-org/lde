--- Runs many programs at the same time, each with a limit, for tools that try out lde.
const process = require("process")
const sleep = require("util.system").sleep
const Terminal = require("tui").Terminal

const terminal = Terminal.new("stderr")
const POLL_MILLISECONDS = 2

---@class harness.Result
---@field code number? # nil if it took too long, or could not be started.
---@field output string # Of stdout.
---@field errors string # Of stderr.
---@field isTimeout boolean
---@field seconds number
---@field peak number? # The most memory it had, in bytes. Only on Linux.

---@class harness.Options
---@field cwd string?
---@field env table<string, string>?
---@field seconds number # The limit.

const harness = {}

---@param pid integer
---@return number?
local function readPeak(pid)
	const file = jit.os == "Linux" and io.open("/proc/" .. pid .. "/status")
	if not file then return nil end ---@cast file file*
	const kilobytes = (file:read("*a") or ""):match("VmHWM:%s*(%d+)")
	file:close()
	return kilobytes and (tonumber(kilobytes) or 0) * 1024 or nil
end

---@return number seconds
function harness.now() return terminal:now() end

--- Runs a program. Only within `each`, where others go on in the meantime. There is no input, so that a question gets an
--- end instead of an answer.
---@param program string
---@param args string[]
---@param options harness.Options
---@return harness.Result
function harness.exec(program, args, options)
	const start = harness.now()
	const child, err = process.spawn(program, args, {
		cwd = options.cwd, env = options.env, stdin = "", stdout = "pipe", stderr = "pipe",
	})
	if not child then
		return { output = "", errors = err or "it cannot be started", isTimeout = false, seconds = 0 }
	end ---@cast child -nil
	local peak ---@type number?
	while true do
		peak = readPeak(child.pid) or peak
		const code = child:poll()
		const seconds = harness.now() - start
		if code then
			const _, output, errors = child:wait()
			return { code = code, output = output or "", errors = errors or "", isTimeout = false, seconds = seconds, peak = peak }
		end
		if seconds > options.seconds then
			-- Nobody waits for what it was writing: a program it has started may still hold the pipe.
			child:kill(true)
			return { output = "", errors = "", isTimeout = true, seconds = seconds }
		end
		coroutine.yield()
	end
end

--- Does the work for each item, a few at a time. The order in which they are done is any.
---@generic T
---@param items T[]
---@param limit integer
---@param work fun(item: T, index: integer)
---@param tick fun()? # Called again and again meanwhile, to show how far it is.
function harness.each(items, limit, work, tick)
	const running = {} ---@type thread[]
	local nextIndex = 1
	while nextIndex <= #items or #running > 0 do
		while #running < limit and nextIndex <= #items do
			const index = nextIndex
			const item = assert(items[index])
			nextIndex += 1
			running[#running + 1] = coroutine.create(|| -> work(item, index))
		end
		for index = #running, 1, -1 do
			const thread = assert(running[index])
			const isDone, err = coroutine.resume(thread)
			if not isDone then error(debug.traceback(thread, tostring(err)), 0) end
			if coroutine.status(thread) == "dead" then table.remove(running, index) end
		end
		if tick then tick() end
		sleep(POLL_MILLISECONDS)
	end
end

return harness
