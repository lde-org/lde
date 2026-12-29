--- `lde test` outside of a package: tests every package below this directory.
const childPool = require("util.child-pool")
const env = require("env")
const fs = require("fs")
const path = require("path")

const coverage = require("lde.testing.coverage")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const exchange = require("lde.testing.exchange")
const findPackages = require("lde.util.find-packages")
const Report = require("lde.testing.report")
const runTests = require("lde-core.testing")

--- What the user asked for.
---@class lde.testing.Request
---@field filters string[]
---@field jobs integer? # Without it, everything runs in this process.
---@field hasCoverage boolean
---@field coverageFile string?

---@alias lde.testing.onResults fun(pkg: lde.Package, results: lde.TestResults, output: string?)

--- Files and directories are meant from here, but the tests run in the directory of their package.
---@param filters string[]
---@return string[]
local function resolveFilters(filters)
	const resolved = {} ---@type string[]
	for index, filter in ipairs(filters) do
		resolved[index] = fs.exists(filter) and path.resolve(env.cwd(), filter) or filter
	end
	return resolved
end

--- Each package in a process of its own, which then runs several files at once.
---@param packages lde.Package[]
---@param request lde.testing.Request
---@param jobs integer
---@param report lde.testing.Report
---@param onResults lde.testing.onResults
local function runParallel(packages, request, jobs, report, onResults)
	const workers = math.min(#packages, math.max(2, math.floor(jobs / 4)))
	const sorted, files = {}, {} ---@type lde.Package[], table<lde.Package, integer>
	local left = 0
	for index, pkg in ipairs(packages) do
		sorted[index], files[pkg] = pkg, 0
		if fs.isdir(pkg:getTestDir()) then
			for _ in fs.scan(pkg:getTestDir(), "**/*.test.*") do files[pkg] += 1 end
		end
		left += files[pkg]
	end
	table.sort(sorted, function(a, b)
		if files[a] ~= files[b] then return files[a] > files[b] end
		return a:getDir() < b:getDir()
	end)
	-- All of them together never use more than `jobs`. The largest package comes first. Each gets its share of what is
	-- free then, by how many test files it has of those that are left, and leaves at least one for each other worker.
	local free, running = jobs, 0
	const taken = {} ---@type table<lde.Package, integer>
	local finished = 0
	report:running("Testing", 0, #packages)

	childPool.run({
		items = sorted,
		jobs = workers,
		onTick = function() report:tick() end,
		---@param pkg lde.Package
		---@param resultsFile string
		arguments = function(pkg, resultsFile)
			running += 1
			const count = files[pkg] or 0
			const share = math.ceil(free * count / math.max(left, 1))
			const own = math.max(1, math.min(share, free - (workers - running)))
			left -= count
			taken[pkg] = own
			free -= own
			const arguments = {
				"-C", pkg:getDir(), "--tree", dirs.getDir(), "test", "--results", resultsFile, "--jobs", tostring(own),
			}
			if request.hasCoverage then arguments[#arguments + 1] = "--coverage" end
			arguments[#arguments + 1] = "--"
			for _, filter in ipairs(request.filters) do arguments[#arguments + 1] = filter end
			return arguments
		end,
		---@param pkg lde.Package
		---@param ended lde.childPool.Ended
		onEnd = function(pkg, ended)
			free += taken[pkg] or 0
			running -= 1
			finished += 1
			report:running("Testing", finished, #packages)
			onResults(pkg, exchange.readPackage(pkg, ended), ended.output)
		end,
	})
end

---@param packages lde.Package[]
---@param request lde.testing.Request
---@param onResults lde.testing.onResults
local function runOneByOne(packages, request, onResults)
	const root = env.cwd()
	for _, pkg in ipairs(packages) do
		env.chdir(pkg:getDir())
		const results = runTests(pkg, nil, request.filters, { jobs = request.jobs, hasCoverage = request.hasCoverage })
		env.chdir(root)
		onResults(pkg, results)
	end
end

--- Does not return if a test failed.
---@param request lde.testing.Request
local function runWorkspace(request)
	const packages = findPackages(env.cwd(), true)
	if #packages == 0 then
		errors.raise("No packages with tests found", { hint = "Add tests/*.test.lua to a package to get started." })
	end

	const report = Report.new()
	const coverages = {} ---@type lde.CoverageReport[]
	const hasFilters = #request.filters > 0
	local hasMatch = false

	---@param pkg lde.Package
	---@param results lde.TestResults
	---@param output string?
	local function onResults(pkg, results, output)
		-- A package without matching files is fine as long as another one has some.
		const isEmpty = not results.external and not results.error and #results.files == 0
		hasMatch = hasMatch or not isEmpty
		if results.error and results.failures == 0 then results.total, results.failures = 1, 1 end
		report.packages += 1
		report:add(results)
		if not hasFilters or not isEmpty then report:package(pkg, results, output) end
		if request.hasCoverage and not isEmpty then
			coverages[#coverages + 1] = coverage.show(pkg, results)
			print()
		end
	end

	request.filters = resolveFilters(request.filters)
	const jobs = request.jobs
	if jobs and jobs > 1 and #packages > 1 then
		runParallel(packages, request, jobs, report, onResults)
	else
		runOneByOne(packages, request, onResults)
	end

	report:finish()
	if request.coverageFile and #coverages > 0 then coverage.write(coverages, request.coverageFile) end
	if not hasMatch then
		errors.raise(hasFilters and "No test files match: " .. table.concat(request.filters, ", ")
			or "No tests found in any package (expected *.test.lua files)")
	end
	if report.failed > 0 then os.exit(1) end
end

return runWorkspace
