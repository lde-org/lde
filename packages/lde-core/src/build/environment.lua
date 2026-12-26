--- The environment variables and the current directory belong to the whole process, so whoever needs others for a
--- moment has to put them back.
const env = require("env")

const environment = {}

--- Runs a function with other variables in another directory. Both are restored afterwards, also if it fails.
---@generic T
---@param variables table<string, string>
---@param dir string
---@param body fun(): T
---@return boolean isDone
---@return T|string # What it returned, or the error.
function environment.run(variables, dir, body)
	const previousDir = env.cwd()
	-- A variable which was not set is removed again. Setting it to "" is something else: make does nothing then.
	const previous = {} ---@type table<string, string>
	for name, value in pairs(variables) do
		previous[name] = env.var(name)
		env.set(name, value)
	end
	env.chdir(dir)

	const isDone, result = pcall(body)

	if previousDir then env.chdir(previousDir) end
	for name in pairs(variables) do env.set(name, previous[name]) end
	return isDone, result
end

return environment
