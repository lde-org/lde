--- Runs each test file in a process of its own, several at once. A file that waits for the network or a compiler
--- then holds up nothing else, and one that crashes takes no other with it.
const childPool = require("util.child-pool")
const path = require("path")

const dirs = require("lde-core.home.dirs")

---@class lde.testing.ShardOptions
---@field jobs integer
---@field coverage lde.Coverage?
---@field reporter lde.TestReporter?

--- What a shard writes. See `runShard` in the command `lde test`.
---@alias lde.testing.ShardResults { results: lde.TestResult[], error: string?, coverage: table<string, string>? }

---@param testsDir string
---@param names string[]
---@param options lde.testing.ShardOptions
---@return lde.TestFileResult[] # In the order of `names`.
local function runShards(testsDir, names, options)
	const byName = {} ---@type table<string, lde.TestFileResult>
	const reporter, coverage = options.reporter, options.coverage
	local finished = 0

	childPool.run({
		items = names,
		jobs = options.jobs,
		onTick = reporter?.onTick,
		---@param name string
		---@param resultsFile string
		arguments = function(name, resultsFile)
			const arguments = { "--tree", dirs.getDir(), "test", "--shard-file", path.join(testsDir, name), "--shard-results", resultsFile }
			if coverage then arguments[#arguments + 1] = "--coverage" end
			return arguments
		end,
		---@param name string
		---@param ended lde.childPool.Ended
		onEnd = function(name, ended)
			const shard = (ended.results or { results = {}, error = ended.error }) --[[@as lde.testing.ShardResults]]
			if coverage and shard.coverage then coverage:add(shard.coverage) end
			const file = { file = name, results = shard.results, error = shard.error } ---@type lde.TestFileResult
			byName[name] = file
			finished += 1
			if reporter then reporter.onFile(file, ended.output, finished, #names) end
		end,
	})

	const files = {} ---@type lde.TestFileResult[]
	for index, name in ipairs(names) do files[index] = assert(byName[name]) end
	return files
end

return runShards
