const process = require("process")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const exchange = require("lde.testing.exchange")
const Package = require("lde-core.package")
const runTests = require("lde-core.testing")
const verbosity = require("lde-core.base.verbosity")

const MAX_DEFAULT_JOBS = 8

--- One job for each processor. More than a few do not help, as the slowest file decides.
---@return integer
local function defaultJobs()
	const _, output = process.exec("nproc")
	const processors = tonumber(output or "") or tonumber(os.getenv("NUMBER_OF_PROCESSORS")) or 4
	return math.min(processors, MAX_DEFAULT_JOBS)
end

---@param pkg lde.Package
---@param request lde.testing.Request
local function testPackage(pkg, request)
	const filters = request.filters
	const report = require("lde.testing.report").new()
	const results = runTests(pkg, report:reporter(pkg), filters, { jobs = request.jobs, hasCoverage = request.hasCoverage })
	if results.error then errors.raise(results.error) end

	const external = results.external
	if external then
		if external.command then
			console.error("The test command ended with exit code " .. external.exitCode .. ": " .. external.command)
		end
		report:package(pkg, results)
	elseif #results.files == 0 then
		errors.raise(#filters > 0 and "No test files match: " .. table.concat(filters, ", ")
			or "No tests found in: " .. pkg:getTestDir() .. " (expected *.test.lua files)")
	else
		report:add(results)
		report:finish()
	end

	if request.hasCoverage then
		const coverage = require("lde.testing.coverage")
		const found = coverage.show(pkg, results)
		if found and request.coverageFile then coverage.write({ found }, request.coverageFile) end
	end
	if results.failures > 0 then os.exit(1) end
end

---@param value string?
---@return integer?
local function readJobs(value)
	if not value then return nil end
	const jobs = tonumber(value)
	if not jobs or jobs < 1 or jobs % 1 ~= 0 then errors.raise("--jobs takes a whole number from 1 on, not '" .. value .. "'") end
	return jobs
end

---@param args clap.Args
local function run(args)
	const isWatched = args:flag("watch")
	const shardFile, shardResults, resultsFile = args:option("shard-file"), args:option("shard-results"), args:option("results")
	const jobs = readJobs(args:option("jobs"))
	const coverageFile = args:option("json") or args:flag("json") and "coverage.json" or nil
	const hasCoverage = args:flag("coverage") or coverageFile ~= nil
	args:flag("") -- `--`
	const filters = args:drain()

	if isWatched then require("lde.testing.watch")(filters, hasCoverage) end

	const pkg = Package.open()
	if shardFile and shardResults and pkg then
		exchange.runShard(pkg, shardFile, shardResults, hasCoverage)
		return
	end

	---@type lde.testing.Request
	const request = {
		filters = filters,
		-- With --verbose everything is shown when it happens, which takes a single process.
		jobs = not verbosity.isVerbose and (jobs or defaultJobs()) or nil,
		hasCoverage = hasCoverage,
		coverageFile = coverageFile,
	}
	if not pkg then
		require("lde.testing.workspace")(request)
	elseif resultsFile then
		exchange.writePackage(runTests(pkg, nil, filters, { jobs = request.jobs, hasCoverage = hasCoverage }), resultsFile)
	else
		testPackage(pkg, request)
	end
end

---@type lde.Command
return {
	name = "test",
	usage = "lde test [<filter>...]",
	description = "Run all *.test.lua files (Teal .tl tests are compiled first), or every package's tests when run outside a package.",
	arguments = "<filter>  Optional glob patterns limiting which test files run",
	options = {
		{ name = "--watch", text = "Re-run tests on file changes" },
		{ name = "--coverage", text = "Print a per-file line coverage report" },
		{
			name = "--json", value = "file",
			text = "Also write the coverage report as JSON (default: coverage.json; implies --coverage)",
		},
		{
			name = "--jobs", value = "n",
			text = "Test files (and packages) to run at once (default: one per CPU, max 8)",
		},
	},
	run = run,
}
