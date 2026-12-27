--- Makes the Lua state a program runs in, and the surroundings it expects.
const env = require("env")
const lua = require("lua-sys")

--- How a program is run.
---@class lde.ExecuteOptions
---@field luaProgram string? # How to start another Lua, for arg[-1].
---@field env table<string, string>?
---@field args string[]? # args[0] is what the program is called.
---@field globals table<string, unknown>?
---@field packagePath string?
---@field packageCPath string?
---@field cwd string?
---@field profiling lde.ProfilingOptions?

--- The state shares the working directory and the environment variables with lde itself.
---@param cwd string?
---@param variables table<string, string>?
---@return fun() restore
local function enter(cwd, variables)
	const before = {} ---@type table<string, string | false>
	for name, value in pairs(variables or {}) do
		before[name] = env.var(name) or false
		env.set(name, value)
	end
	const workingDir = cwd and env.cwd()
	if cwd then env.chdir(cwd) end
	return function()
		for name, value in pairs(before) do env.set(name, value or nil) end
		if workingDir then env.chdir(workingDir) end
	end
end

--- Close the state and call `cleanup` when done.
---@param options lde.ExecuteOptions?
---@return lua.State state
---@return lua.Table globals
---@return fun() cleanup
local function createState(options)
	const settings = options or {} ---@type lde.ExecuteOptions
	const cleanup = enter(settings.cwd, settings.env)
	const state = lua:lde():new()
	const globals = state:globals()
	const guestPackage = globals.package --[[@as { path: string, cpath: string }]]
	if settings.packagePath then guestPackage.path = settings.packagePath end
	if settings.packageCPath then guestPackage.cpath = settings.packageCPath end
	for name, value in pairs(settings.globals or {}) do globals[name] = value end

	const arguments = settings.args or {}
	const argTable = state:table(arguments)
	if not arguments[0] then argTable:set(0, "?") end
	globals.arg = argTable
	return state, globals, cleanup
end

return createState
