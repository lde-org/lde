--- Runs the tests of a package. It prints nothing: a reporter is told what happens.
const fs = require("fs")
const path = require("path")

const build = require("lde-core.build")
const hasSpecs = require("lde-core.testing.external.specs")
const install = require("lde-core.install")
const Coverage = require("lde-core.testing.coverage")
const runFile = require("lde-core.testing.file")
const testFiles = require("lde-core.testing.files")
const verbosity = require("lde-core.base.verbosity")

---@class lde.TestResults
---@field files lde.TestFileResult[]
---@field total integer # Without skipped ones.
---@field failures integer
---@field skipped integer
---@field error string?
---@field external lde.testing.External? # If something else ran them, which only says whether they passed.
---@field coverage lde.Coverage?

---@class lde.TestReporter
---@field onFile fun(result: lde.TestFileResult, output: string, finished: integer, total: integer) # A file is done. `output` is what it printed, if that did not go to the terminal.
---@field onTick (fun())? # Again and again while lde waits for other processes.

---@class lde.TestOptions
---@field jobs integer? # How many files at once, each in a process of its own. Without it, all run in this one.
---@field hasCoverage boolean?

--- A file that could not run counts as a failed test.
---@param files lde.TestFileResult[]
---@param coverage lde.Coverage?
---@return lde.TestResults
local function summarize(files, coverage)
	local total, failures, skipped = 0, 0, 0
	for _, file in ipairs(files) do
		for _, result in ipairs(file.results) do
			if result.skipped then
				skipped += 1
			else
				total += 1
				if not result.ok then failures += 1 end
			end
		end
		if file.error then
			total += 1
			failures += 1
		end
	end
	return { files = files, total = total, failures = failures, skipped = skipped, coverage = coverage }
end

--- One file after the other in this process, so that what they print can be seen at once.
---@param package lde.Package
---@param testsDir string
---@param names string[]
---@param options lde.testing.ShardOptions
---@return lde.TestFileResult[]
local function runHere(package, testsDir, names, options)
	const files = {} ---@type lde.TestFileResult[]
	for index, name in ipairs(names) do
		const file = runFile(package, path.join(testsDir, name), name, options.coverage)
		files[index] = file
		if options.reporter then options.reporter.onFile(file, "", index, #names) end
	end
	return files
end

---@param package lde.Package
---@param reporter lde.TestReporter?
---@param filters string[]? # Files, directories or patterns.
---@param options lde.TestOptions?
---@return lde.TestResults
local function runTests(package, reporter, filters, options)
	const jobs, hasCoverage = options?.jobs, options?.hasCoverage == true
	verbosity.quietly(function()
		install.dependencies(package)
		install.devDependencies(package)
		build.run(package)
	end)
	const testDir = package:getTestDir()
	const hasOwnTests = not package.rock and fs.exists(testDir)
	if package.rock or not hasOwnTests and hasSpecs(package:getDir()) then
		return require("lde-core.testing.external")(package, filters or {}, hasCoverage)
	end
	if not hasOwnTests then
		return { files = {}, total = 0, failures = 0, skipped = 0, error = "No tests directory found in package: " .. testDir }
	end

	const testsDir = testFiles.expose(package)
	const names = testFiles.select(package, testsDir, filters or {})
	const coverage = hasCoverage and Coverage.ofPackage(package) or nil
	const run = { jobs = jobs or 1, coverage = coverage, reporter = reporter } ---@type lde.testing.ShardOptions
	-- Also with one job: what a file sets in the environment is not there for the next.
	if jobs and #names > 1 then
		return summarize(require("lde-core.testing.shards")(testsDir, names, run), coverage)
	end
	return summarize(runHere(package, testsDir, names, run), coverage)
end

return runTests
