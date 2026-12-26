--- Runs the tests with busted, and with luacov if the coverage is asked for.
const fs = require("fs")
const path = require("path")

--- luacov only counts while the tests run. Its own program makes the report.
---@param run lde.testing.ExternalRun
---@return string? summary
local function readCoverage(run)
	const luacov = path.join(run.package:getModulesDir(), "luacov", "luacov")
	if not fs.exists(luacov) then return nil end
	run.interpreter:run(run, { luacov })
	const report = fs.read(path.join(run.package:getDir(), "luacov.report.out"))
	return report and report:match("\n(Summary\n.*)")
end

---@type lde.testing.Backend
const busted = {
	dependencies = { busted = { luarocks = "busted" } },
	run = function(run)
		const modulesDir = run.package:getModulesDir()
		const program = path.join(modulesDir, "busted", "busted")
		const source = fs.read(program)
		if not source then return nil, "busted was installed but its runner was not found at " .. program end
		-- Busted takes all files beside its program for its own, and crashes when it looks for the one with a test.
		const copy = path.join(modulesDir, "busted-cli.lua")
		if fs.read(copy) ~= source then fs.write(copy, source) end

		const arguments = { copy }
		if run.hasCoverage then arguments[2] = "--coverage" end
		for _, flag in ipairs(run.flags) do arguments[#arguments + 1] = flag end
		for _, filter in ipairs(run.filters) do arguments[#arguments + 1] = filter end
		return {
			exitCode = run.interpreter:run(run, arguments),
			hasCoverage = run.hasCoverage,
			coverageSummary = run.hasCoverage and readCoverage(run) or nil,
		}
	end,
}

return busted
