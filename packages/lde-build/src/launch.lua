--- Starts the programs of a build, locked in if the system can do that.
const process = require("process")

const launch = {}

---@class lde.build.Launch
---@field wrap lde.build.wrap?
---@field variables table<string, string>? # Of the environment, for what is not locked in.

--- What to start for a program.
---@param how lde.build.Launch
---@param program string
---@param args string[]
---@param options process.Options
---@return string program
---@return string[] args
---@return process.Options
function launch.prepare(how, program, args, options)
	const wrap = how.wrap
	local executable, all, variables = program, args, how.variables or {}
	if wrap then executable, all, variables = wrap(program, args) end
	const env = {} ---@type table<string, string>
	for _, list in ipairs({ options.env or {}, variables }) do
		for name, value in pairs(list) do env[name] = value end
	end
	const changed = {} ---@type table<string, unknown>
	for name, value in pairs(options) do changed[name] = value end
	changed.env = env
	-- The arguments of lde have no rules of cmd.exe to follow.
	if wrap then changed.unsafe = nil end
	return executable, all, changed --[[@as process.Options]]
end

---@param how lde.build.Launch
---@param program string
---@param args string[]
---@param options process.Options
---@return number? code
---@return string? stdout
---@return string? stderr
function launch.exec(how, program, args, options) return process.exec(launch.prepare(how, program, args, options)) end

return launch
