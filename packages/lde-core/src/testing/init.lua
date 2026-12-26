--- Runs the tests of a package. It prints nothing: a reporter is told what happens.
const fs = require("fs")
const path = require("path")
const ffi = require("ffi")
const lua = require("lua-sys")

const install = require("lde-core.install")
const build = require("lde-core.build")
const ldetest = require("lde-test.test")
const coverageModule = require("lde-core.testing.coverage")
const progress = require("lde-core.base.progress")
const verbosity = require("lde-core.base.verbosity")
const testFiles = require("lde-core.testing.files")

---@class lde.TestFileResult
---@field file    string
---@field results lde.test.Result[]
---@field error   string?

---@class lde.TestResults
---@field package  lde.Package
---@field files    lde.TestFileResult[]
---@field total    number
---@field failures number
---@field skipped  number
---@field error    string?
---@field external boolean? # true when tests ran under an external runner (busted)
---@field coverageRan boolean? # external runner was asked to collect coverage (busted --coverage)
---@field exitCode number? # exit code of the external runner
---@field command string? # The test command that failed.
---@field coverageSummary string? # What luacov found.
---@field coverage lde.Coverage? # line coverage collected during the run (--coverage)

---@class lde.TestReporter
---@field onFile fun(result: lde.TestFileResult, output: string, finished: integer, total: integer) # A file is done. `output` is what it printed, if that did not go to the terminal.
---@field onTick (fun())? # Again and again while lde waits for other processes.

---@param pkg lde.Package
local function getLuaPathsForPackage(pkg)
	local modulesDir = pkg:getModulesDir()
	local luaPath =
		path.join(modulesDir, "?.lua") .. ";"
		.. path.join(modulesDir, "?", "init.lua") .. ";"
	const luaCPath =
		ffi.os == "Linux" ? path.join(modulesDir, "?.so") .. ";" :
		ffi.os == "Windows" ? path.join(modulesDir, "?.dll") .. ";" :
		path.join(modulesDir, "?.so") .. ";" .. path.join(modulesDir, "?.dylib") .. ";"
	return luaPath, luaCPath
end

---@param testFile string
---@param name string # The file below the tests directory.
---@param luaPath string
---@param luaCPath string
---@param coverage lde.Coverage?
---@return lde.TestFileResult
local function runTestFile(testFile, name, luaPath, luaCPath, coverage)
	const source, readError = fs.read(testFile)
	if not source then return { file = name, results = {}, error = "Could not read: " .. (readError or "?") } end

	const state = lua.new()
	const guestPackage = (state:globals() --[[@as { package: { path: string?, cpath: string? } }]]).package
	guestPackage.path, guestPackage.cpath = luaPath, luaCPath

	-- The hook turns off the JIT compiler of the state.
	if coverage then state:setHook(function(event, info) coverage:hook(event, info) end, "line") end

	const results = {} ---@type lde.test.Result[]
	local startedAt = 0
	---@param result lde.test.Result
	local function record(result) results[#results + 1] = result end
	local function elapsed() return math.floor((progress.now() - startedAt) * 1000) end

	const runSuite = ldetest.setup(state, {
		onStart = function() startedAt = progress.now() end,
		onPass = function(test) record({ name = test, ok = true, ms = elapsed() }) end,
		onFail = function(test, err) record({ name = test, ok = false, error = err, ms = elapsed() }) end,
		onSkip = function(test) record({ name = test, ok = true, skipped = true }) end,
	})

	-- Named by its path, as packages like git2-sys look for their native libraries beside the source file.
	local isDone, err = pcall(state.eval, state, source, "@" .. testFile)
	if isDone then
		-- For tests which install packages themselves. The state has its own copy of the module.
		if not verbosity.isVerbose then
			pcall(state.eval, state, [[
				local verbosity = package.loaded["lde-core.base.verbosity"]
				if verbosity then verbosity.isQuiet = true end
			]], "@lde-test.quiet")
		end
		isDone, err = pcall(runSuite)
	end
	state:close()

	if not isDone then return { file = name, results = {}, error = tostring(err) } end
	-- The file would test nothing without anybody noticing.
	if #results == 0 then return { file = name, results = {}, error = "No tests were registered" } end
	return { file = name, results = results }
end

--- A file that could not run counts as a failed test.
---@param files lde.TestFileResult[]
---@return integer total # Without skipped ones.
---@return integer failures
---@return integer skipped
local function count(files)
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
	return total, failures, skipped
end

---@param package lde.Package
---@param reporter lde.TestReporter?
---@param filters string[]?
---@param options { coverage: boolean?, jobs: integer?, isShard: boolean? }?
---@return lde.TestResults
local function runTests(package, reporter, filters, options)
	options = options or {}
	-- What started this shard has installed the package.
	if not options.isShard then
		verbosity.quietly(function()
			install.dependencies(package)
			install.devDependencies(package)
			build.run(package)
		end)
	end

	if package.rock then
		return require("lde-core.testing.external")(package, filters, options.coverage)
	end

	const testDir = package:getTestDir()
	if not fs.exists(testDir) then
		return {
			package = package, files = {}, total = 0, failures = 0, skipped = 0,
			error = "No tests directory found in package: " .. testDir,
		}
	end

	const coverage = options.coverage and coverageModule.new({
		package:getTargetDir() .. path.separator,
		package:getSrcDir() .. path.separator,
	}, package:getDir()) or nil

	const testsDir = testFiles.expose(package, testDir)
	const names = testFiles.select(package, testsDir, filters)

	local files
	if options.jobs and options.jobs > 1 and #names > 1 and not coverage and not verbosity.isVerbose then
		files = require("lde-core.testing.shards")(names, options.jobs, reporter)
	else
		const luaPath, luaCPath = getLuaPathsForPackage(package)
		files = {} ---@type lde.TestFileResult[]
		for index, name in ipairs(names) do
			const file = runTestFile(path.join(testsDir, name), name, luaPath, luaCPath, coverage)
			files[index] = file
			if reporter then reporter.onFile(file, "", index, #names) end
		end
	end

	const total, failures, skipped = count(files)
	return {
		package = package, files = files, total = total, failures = failures, skipped = skipped, coverage = coverage,
	}
end

return runTests
