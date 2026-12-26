--- `lde test` outside of a package: tests every package below this directory.
const env = require("env")

const childPool = require("util.child-pool")
const runTests = require("lde-core.testing")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const verbosity = require("lde-core.base.verbosity")
const coverage = require("lde.testing.coverage")
const findPackages = require("lde.testing.packages")
const Report = require("lde.testing.report")

---@param packages lde.Package[]
---@param filters string[]
---@param jobs integer
---@param report lde.testing.Report
---@param onResults fun(pkg: lde.Package, results: lde.TestResults, output: string?)
local function runParallel(packages, filters, jobs, report, onResults)
	const workers = math.min(#packages, math.max(2, math.floor(jobs / 4)))
	const jobsEach = math.max(1, math.floor(jobs / workers))
	local finished = 0
	report:running("Testing", 0, #packages)

	childPool.run({
		items = packages,
		jobs = workers,
		pollMs = 5,
		prefix = "lde-pkgs",
		tick = function() report:tick() end,
		---@param pkg lde.Package
		---@param resultsFile string
		argvFor = function(pkg, resultsFile)
			const args = { "-C", pkg:getDir(), "test", "--results", resultsFile, "--jobs", tostring(jobsEach) }
			if dirs.getDir() ~= dirs.getUserDir() then
				args[#args + 1] = "--tree"
				args[#args + 1] = dirs.getDir()
			end
			for _, filter in ipairs(filters) do args[#args + 1] = filter end
			return args
		end,
		---@param pkg lde.Package
		---@param err string?
		spawnErrorResult = function(pkg, err)
			return { files = {}, total = 1, failures = 1, error = "failed to start a process: " .. (err or "spawn failed") }
		end,
		---@param pkg lde.Package
		---@param decoded lde.TestResults?
		---@param output string
		---@param exitCode number?
		onDone = function(pkg, decoded, output, exitCode)
			finished += 1
			report:running("Testing", finished, #packages)
			onResults(pkg, decoded or {
				package = pkg, files = {}, total = 1, failures = 1, skipped = 0,
				error = "the test process ended early" .. (exitCode and " with exit code " .. exitCode or ""),
			}, output)
		end,
	})
end

--- Does not return if a test failed.
---@param filters string[]
---@param options { jobs: integer, coverage: boolean, coverageFile: string? }
local function runWorkspace(filters, options)
	const root = env.cwd()
	const packages = findPackages(root)
	if #packages == 0 then
		errors.raise("No packages with tests found", { hint = "Add tests/*.test.lua to a package to get started." })
	end

	const report = Report.new()
	const coverages = {} ---@type lde.CoverageReport[]
	local hasMatch = false

	---@param pkg lde.Package
	---@param results lde.TestResults
	---@param output string?
	local function onResults(pkg, results, output)
		-- A package without matching files is fine as long as another one has some.
		if results.external or results.error or #results.files > 0 then hasMatch = true end
		if results.error and results.failures == 0 then results.total, results.failures = 1, 1 end
		report.packages += 1
		report:add(results)
		if #filters == 0 or results.error or #results.files > 0 then report:package(pkg, results, output) end
		if options.coverage then
			if results.coverage then
				const found = coverage.of(pkg, results.coverage)
				coverages[#coverages + 1] = found
				coverage.print(found)
				print()
			else
				coverage.printExternal(results)
			end
		end
	end

	if options.jobs > 1 and #packages > 1 and not options.coverage and not verbosity.isVerbose then
		runParallel(packages, filters, options.jobs, report, onResults)
	else
		for _, pkg in ipairs(packages) do
			-- As if the tests were started in the package.
			env.chdir(pkg:getDir())
			const results = runTests(pkg, nil, filters, { coverage = options.coverage, jobs = options.jobs })
			env.chdir(root)
			onResults(pkg, results)
		end
	end

	report:finish()
	if options.coverageFile and #coverages > 0 then coverage.write(coverages, options.coverageFile) end

	if not hasMatch then
		errors.raise(#filters > 0 and "No test files match: " .. table.concat(filters, ", ")
			or "No tests found in any package (expected *.test.lua files)")
	end
	if report.failed > 0 then os.exit(1) end
end

return runWorkspace
