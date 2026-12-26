--- How the processes of `lde test` tell each other what they found: as a JSON file.
const errors = require("lde-core.base.error")
const fs = require("fs")
const json = require("lde-core.base.json")

const Coverage = require("lde-core.testing.coverage")
const runFile = require("lde-core.testing.file")

const exchange = {}

---@param file string
---@param content json.Value | table<string, unknown>
local function write(file, content)
	if not fs.write(file, json.encode(content)) then errors.raise("Failed to write the test results to " .. file) end
end

--- Runs a single file for the process that started this one.
---@param package lde.Package
---@param testFile string
---@param resultsFile string
---@param hasCoverage boolean
function exchange.runShard(package, testFile, resultsFile, hasCoverage)
	const coverage = hasCoverage and Coverage.ofPackage(package) or nil
	const file = runFile(package, testFile, testFile, coverage)
	write(resultsFile, { results = file.results, error = file.error, coverage = coverage and coverage:export() or nil })
end

---@param results lde.TestResults
---@param resultsFile string
function exchange.writePackage(results, resultsFile)
	write(resultsFile, {
		total = results.total,
		failures = results.failures,
		skipped = results.skipped,
		error = results.error,
		files = results.files,
		external = results.external,
		coverage = results.coverage and results.coverage:export() or nil,
	})
end

---@param package lde.Package
---@param ended lde.childPool.Ended
---@return lde.TestResults
function exchange.readPackage(package, ended)
	const written = ended.results
	if not written then return { files = {}, total = 1, failures = 1, skipped = 0, error = ended.error } end
	const exported = written.coverage --[[@as table<string, string>?]]
	const results = written --[[@as lde.TestResults]]
	results.coverage = nil
	if exported then
		results.coverage = Coverage.ofPackage(package)
		results.coverage:add(exported)
	end
	return results
end

return exchange
