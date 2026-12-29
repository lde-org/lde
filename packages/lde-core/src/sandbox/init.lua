--- Locks a process in, with what the operating system has for that: it can only write to a few directories, only read
--- what a build needs, and what it starts is locked in with it. It has the internet, but no services of this machine. There is no way out again.
---
--- A process that is started for somebody else is wrapped: `lde __sandbox` locks itself in, and becomes that program.
const json = require("lde-core.base.json")

--- What is allowed. Paths are absolute, and may be files. Those which do not exist are skipped.
---@class lde.sandbox.Policy
---@field write string[] # Also to read, and to run.
---@field read string[] # Also to run.
---@field shared string[]? # Of those to read, what is the same for each build.
---@field project string? # Where the modules of the project are. Its builds may run at the same time.
---@field readsProject boolean? # Whether this one may read what the others there make.
---@field variables table<string, string>? # The whole environment of a program that is started.

---@interface lde.sandbox.Backend
---@field isSupported fun(): boolean
---@field limit fun()? # Limits the processor time of this process.
---@field restrict (fun(policy: lde.sandbox.Policy))? # Locks this process in. nil if that only works for a new one.
---@field prepare fun(policy: lde.sandbox.Policy)?
---@field run fun(policy: lde.sandbox.Policy, program: string, args: string[], variables: string[]): never

const BACKENDS = { ---@type table<string, string>
	Linux = "lde-core.sandbox.linux", OSX = "lde-core.sandbox.macos", Windows = "lde-core.sandbox.windows",
}

--- Carries the policy to `lde __sandbox`, which does not hand it on.
const VARIABLE = "LDE_SANDBOX"

const sandbox = {}

---@return lde.sandbox.Backend?
local function getBackend()
	const name = BACKENDS[jit.os]
	const backend = name and require(name) --[[@as lde.sandbox.Backend]]
	return backend and backend.isSupported() and backend or nil
end

--- Whether this system can do it. An old kernel, an app of Android and FreeBSD cannot.
---@return boolean
function sandbox.isSupported() return getBackend() ~= nil end

--- Limits the processor time of this process, and its priority. The system enforces it, so it also ends a single call
--- which never returns, like a search with a bad pattern.
function sandbox.limit()
	const backend = getBackend()
	if backend and backend.limit then return backend.limit() end
	if jit.os ~= "Windows" then require("lde-core.sandbox.posix").limitWorker() end
end

--- Opens the directories of a build while they are empty. Windows changes the rights of each file on its own, which is
--- slow later, and misses some which are written or moved at that moment.
---@param policy lde.sandbox.Policy
function sandbox.prepare(policy)
	const backend = getBackend()
	if backend and backend.prepare then backend.prepare(policy) end
end

--- Locks this process in, as far as the system can do that to one which runs already.
---@param policy lde.sandbox.Policy
function sandbox.restrict(policy)
	const backend = getBackend()
	if backend and backend.restrict then backend.restrict(policy) end
end

--- What to start instead of a program, so that it is locked in.
---@param executable string # An lde which knows `__sandbox`.
---@param policy lde.sandbox.Policy
---@param program string
---@param args string[]
---@return string program
---@return string[] args
---@return table<string, string> variables
function sandbox.wrap(executable, policy, program, args)
	const all = { "__sandbox", program }
	for _, arg in ipairs(args) do all[#all + 1] = arg end
	return executable, all, { [VARIABLE] = json.encode(policy) }
end

--- `lde __sandbox <program> <arguments>`
---@param args string[]
function sandbox.main(args)
	const policy = json.decode(os.getenv(VARIABLE) or "") --[[@as lde.sandbox.Policy?]]
	const program = table.remove(args, 1)
	const backend = getBackend()
	if not policy or not program or not backend then error("lde __sandbox needs a policy, a program and a system that supports it", 0) end
	const variables = {} ---@type string[]
	for name, value in pairs(policy.variables or {}) do
		variables[#variables + 1] = name .. "=" .. value
	end
	backend.run(policy, program, args, variables)
end

return sandbox
