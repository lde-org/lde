const fs = require("fs")
const json = require("json")
const process = require("process")

const runTests = require("lde-core.testing")
const errors = require("lde-core.base.error")
const Package = require("lde-core.package")
const verbosity = require("lde-core.base.verbosity")

const MAX_DEFAULT_JOBS = 8

--- One job for each processor. More than a few do not help, as the slowest file decides.
---@return integer
local function defaultJobs()
	const _, output = process.exec("nproc")
	const processors = tonumber((output or ""):match("%d+")) or 4
	return math.min(processors, MAX_DEFAULT_JOBS)
end

--- Another lde process reads the results and shows them, so nothing is printed.
---@param file string
---@param results lde.TestResults
local function writeResults(file, results)
	const content = json.encode({
		total = results.total,
		failures = results.failures,
		skipped = results.skipped,
		error = results.error,
		files = results.files,
		external = results.external,
		exitCode = results.exitCode,
	})
	if not content or not fs.write(file, content) then errors.raise("Failed to write the test results to " .. file) end
end

---@param pkg lde.Package
---@param filters string[]
---@param options { jobs: integer, coverage: boolean, coverageFile: string? }
local function testPackage(pkg, filters, options)
	const report = require("lde.testing.report").new()
	const results = runTests(pkg, report:reporter(pkg), filters, { coverage = options.coverage, jobs = options.jobs })
	if results.error then errors.raise(results.error) end
	if not results.external and #results.files == 0 then
		errors.raise(#filters > 0 and "No test files match: " .. table.concat(filters, ", ")
			or "No tests found in: " .. pkg:getTestDir() .. " (expected *.test.lua files)")
	end

	if results.external then
		if results.command then
			require("lde-core.base.console").error("The test command ended with exit code " .. results.exitCode .. ": " .. results.command)
		end
		report:package(pkg, results)
	else
		report:add(results)
		report:finish()
	end

	if options.coverage then
		const coverage = require("lde.testing.coverage")
		if results.coverage then
			const found = coverage.of(pkg, results.coverage)
			coverage.print(found)
			if options.coverageFile then coverage.write({ found }, options.coverageFile) end
		else
			coverage.printExternal(results)
		end
	end
	if results.failures > 0 then os.exit(1) end
end

---@param args clap.Args
local function test(args)
	const isWatched = args:flag("watch")
	const shardFile, shardResults = args:option("shard-file"), args:option("shard-results")
	const resultsFile = args:option("results")
	const jobs = tonumber(args:option("jobs") or "") or nil
	const coverageFile = args:option("json") or args:flag("json") and "coverage.json" or nil
	const hasCoverage = args:flag("coverage") or coverageFile ~= nil

	args:flag("") -- `--`
	const filters = args:drain()

	if isWatched then
		require("lde.testing.watch")(filters, hasCoverage)
	end

	const pkg = Package.open()
	if shardFile or shardResults then
		if not shardFile or not shardResults or not pkg then
			errors.raise("Shard mode needs --shard-file, --shard-results and an openable package")
		end
		writeResults(shardResults, runTests(pkg, nil, { shardFile }, { jobs = 1, isShard = true }))
		return
	end

	const options = {
		-- Lines are counted in this process, and with --verbose the output would be mixed up.
		jobs = (hasCoverage or verbosity.isVerbose) and 1 or jobs or defaultJobs(),
		coverage = hasCoverage,
		coverageFile = coverageFile,
	}
	if not pkg then
		require("lde.testing.workspace")(filters, options)
	elseif resultsFile then
		writeResults(resultsFile, runTests(pkg, nil, filters, { jobs = options.jobs }))
	else
		testPackage(pkg, filters, options)
	end
end

return test
