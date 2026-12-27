--- `lde run --watch`: starts a program again after each change of its files. It is a process of its own, so it does not have
--- to end by itself.
const sleep = require("util.system").sleep

const Changes = require("lde-core.watch.changes")
const Program = require("lde-core.watch.program")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const signals = require("lde-core.watch.signals")

const POLL_MILLISECONDS = 50
--- An editor may write a file in several steps, which are one change.
const SETTLE_MILLISECONDS = 30

---@class lde.RestartOptions
---@field args string[] # For the lde which runs the program.
---@field variables table<string, string>
---@field dirs { dir: string, recursive: boolean }[]
---@field matters fun(file: string): boolean
---@field rebuild (fun(): boolean)? # The program stays as it is if this returns false.

--- Tells about a program which ended with a code of its own. An error has been shown already.
---@param code number
local function tellEnd(code)
	if code > 1 then console.warning("The program ended with exit code " .. code) end
	io.stdout:flush()
end

---@param program lde.watch.Program
---@param changes lde.watch.Changes
---@param options lde.RestartOptions
local function waitForChange(program, changes, options)
	local hasEnded = false
	signals.hold(true)
	while not changes:check(options.matters) do
		if signals.isPending() then
			program:stop()
			break
		end
		const code = not hasEnded and program:getExitCode()
		if code then
			hasEnded = true
			tellEnd(code)
		end
		sleep(POLL_MILLISECONDS)
	end
	signals.hold(false)
	sleep(SETTLE_MILLISECONDS)
	changes:forget()
end

--- Runs until it is killed.
---@param options lde.RestartOptions
---@return never
local function restart(options)
	const changes = Changes.new(options.dirs)
	if not changes then errors.raise("There is no directory to watch") end ---@cast changes -nil
	console.info("Watching " .. console.path(assert(options.dirs[1]).dir))
	io.stdout:flush()
	local program = Program.start(options.args, options.variables)
	while true do
		waitForChange(program, changes, options)
		console.clearScreen()
		console.info("Restarting")
		-- Windows does not replace a library that is in use.
		if jit.os == "Windows" then program:stop() end
		const isBuilt = not options.rebuild or options.rebuild()
		io.stdout:flush()
		if isBuilt then
			program:stop()
			program = Program.start(options.args, options.variables)
		end
	end
end

return restart
