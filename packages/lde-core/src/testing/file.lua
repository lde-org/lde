--- Runs one test file, in a Lua state of its own.
const env = require("env")
const fs = require("fs")
const lua = require("lua-sys")
const ldetest = require("lde-test.test")
const temporary = require("util.temporary")

const progress = require("lde-core.base.progress")
const verbosity = require("lde-core.base.verbosity")
const runPackage = require("lde-core.run.package")

---@class lde.TestResult
---@field name string
---@field ok boolean
---@field error string?
---@field skipped boolean?
---@field ms integer?

---@class lde.TestFileResult
---@field file string
---@field results lde.TestResult[]
---@field error string? # Why the file itself could not run.

---@param package lde.Package
---@return lua.State
local function newState(package)
	const state = lua:lde():new()
	const guest = state:globals() --[[@as { package: { path: string, cpath: string } }]]
	guest.package.path, guest.package.cpath = runPackage.getLuaPaths(package)
	return state
end

--- For tests which use lde itself: they have modules of their own, which do not know that lde is quiet.
---@param state lua.State
local function silence(state)
	state:eval([[
		local verbosity = package.loaded["lde-core.base.verbosity"]
		if verbosity then verbosity.isQuiet = true end
	]])
end

---@param state lua.State
---@param testFile string
---@param source string
---@return lde.TestResult[]
local function runTests(state, testFile, source)
	const results = {} ---@type lde.TestResult[]
	local startedAt = 0
	const run = ldetest.setup(state --[[@as unknown]] --[[@as lde.test.State]], {
		onStart = function() startedAt = progress.now() end,
		onEnd = function(name, err)
			const milliseconds = math.floor((progress.now() - startedAt) * 1000)
			results[#results + 1] = { name = name, ok = not err, error = err, ms = milliseconds }
		end,
		onSkip = function(name) results[#results + 1] = { name = name, ok = true, skipped = true } end,
	})
	-- Named by its path, as packages like git2-sys look for their native libraries beside the source file.
	state:eval(source, "@" .. testFile)
	if not verbosity.isVerbose then silence(state) end
	run()
	return results
end

--- What `env.tmpdir()` returns is a new empty directory while `run` runs. It is deleted afterwards.
---@param run fun()
---@return boolean isDone
---@return string? err
local function inTemporary(run)
	const directory, workingDir = temporary.make(), env.cwd()
	const before = {} ---@type table<string, string | false>
	for name, value in pairs(temporary.variables(directory)) do
		before[name] = env.var(name) or false
		env.set(name, value)
	end
	const isDone, err = pcall(run)
	for name, value in pairs(before) do env.set(name, value or nil) end
	-- The next file expects to be where this one was.
	env.chdir(workingDir)
	temporary.remove(directory)
	return isDone, not isDone and tostring(err) or nil
end

---@param package lde.Package
---@param testFile string
---@param name string # The file as the user knows it.
---@param coverage lde.Coverage?
---@return lde.TestFileResult
local function runFile(package, testFile, name, coverage)
	const source = fs.read(testFile)
	if not source then return { file = name, results = {}, error = "Could not read " .. testFile } end

	const state = newState(package)
	local results = {} ---@type lde.TestResult[]
	const isDone, err = inTemporary(function()
		local function run() results = runTests(state, testFile, source or "") end
		if coverage then coverage:during(state, run) else run() end
	end)
	state:close()

	if not isDone then return { file = name, results = {}, error = err } end
	-- The file would test nothing without anybody noticing.
	if #results == 0 then return { file = name, results = {}, error = "No tests were registered" } end
	return { file = name, results = results }
end

return runFile
