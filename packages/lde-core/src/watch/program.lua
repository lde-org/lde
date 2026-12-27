--- A program that runs in a process of its own, and is stopped together with everything it has started.
const env = require("env")
const process = require("process")
const sleep = require("util.system").sleep

const errors = require("lde-core.base.error")
const system = jit.os == "Windows" and require("lde-core.watch.windows-job") or require("lde-core.watch.posix-tree")

const STEP_MILLISECONDS = 10
--- To close files and connections, before it is ended by force.
const GRACE_MILLISECONDS = 2000

---@class lde.watch.Program
---@field private child process.Child
---@field private tree lde.watch.Tree
local Program = {}
Program.__index = Program

--- What the system knows about the processes below one.
---@class lde.watch.Tree
---@field stop fun(self: lde.watch.Tree, isForced: boolean) # All of them.

---@param args string[] # For lde.
---@param variables table<string, string>
---@return lde.watch.Program
function Program.start(args, variables)
	const child, err = process.spawn(assert(env.execPath(), "no executable path"), args, {
		stdout = "inherit", stderr = "inherit", env = variables,
	})
	if not child then errors.raise("Cannot start the program: " .. tostring(err)) end ---@cast child -nil
	return setmetatable({ child = child, tree = system.of(child) }, Program)
end

---@return number? code # nil while it runs.
function Program:getExitCode() return self.child:poll() end

---@param milliseconds integer
---@return boolean hasEnded
function Program:waitFor(milliseconds)
	for _ = 1, milliseconds / STEP_MILLISECONDS do
		if self:getExitCode() then return true end
		sleep(STEP_MILLISECONDS)
	end
	return self:getExitCode() ~= nil
end

function Program:stop()
	if self:getExitCode() then return end
	self.tree:stop(false)
	self:waitFor(GRACE_MILLISECONDS)
	-- It may be gone, and something it has started not.
	self.tree:stop(true)
	self.child:wait()
end

return Program
