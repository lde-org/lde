--- How much lde prints. One table which everything shares, so setting a field reaches all of it.
const verbosity = {
	isVerbose = false,
	-- `lde ... --json` pipes a report to stdout; progress output must not mix in.
	isQuiet = false,
}

--- Runs a function without what lde says on the way, as the output belongs to something else. With --verbose
--- it is shown anyway.
---@generic T
---@param run fun(): T
---@return T
function verbosity.quietly(run)
	if verbosity.isVerbose then return run() end
	const wasQuiet = verbosity.isQuiet
	verbosity.isQuiet = true
	const isDone, result = pcall(run)
	verbosity.isQuiet = wasQuiet
	if not isDone then error(result, 0) end
	return result
end

return verbosity
