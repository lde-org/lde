--- Runs each test file in a process of its own, several at once. A file that waits for the network or a
--- compiler then holds up nothing else.
const dirs = require("lde-core.global.dirs")
const childPool = require("lde-core.util.childpool")

---@param testFiles string[]
---@param jobs integer
---@param reporter lde.TestReporter?
---@return lde.TestFileResult[] # In the order of `testFiles`.
local function runShards(testFiles, jobs, reporter)
	const byFile = {} ---@type table<string, lde.TestFileResult>
	local finished = 0

	childPool.run({
		items = testFiles,
		jobs = jobs,
		pollMs = 2,
		prefix = "lde-shards",
		tick = reporter and reporter.onTick,
		---@param file string
		---@param resultFile string
		argvFor = function(file, resultFile)
			const args = { "test", "--shard-file", file, "--shard-results", resultFile }
			if dirs.getDir() ~= dirs.getUserDir() then
				args[#args + 1] = "--tree"
				args[#args + 1] = dirs.getDir()
			end
			return args
		end,
		---@param file string
		---@param err string?
		spawnErrorResult = function(file, err)
			return { files = {}, error = "failed to start a process for " .. file .. ": " .. (err or "spawn failed") }
		end,
		---@param file string
		---@param decoded table?
		---@param output string
		---@param exitCode number?
		onDone = function(file, decoded, output, exitCode)
			const result = decoded and decoded.files and decoded.files[1] or { results = {} } ---@type lde.TestFileResult
			result.file = file
			result.error = result.error or decoded and decoded.error
			if not decoded then
				-- After a crash or an os.exit the exit code may be all there is.
				result.error = "the test process ended early" .. (exitCode and " with exit code " .. exitCode or "")
			end
			byFile[file] = result
			finished += 1
			if reporter then reporter.onFile(result, output, finished, #testFiles) end
		end,
	})

	const files = {}
	for index, file in ipairs(testFiles) do files[index] = byFile[file] end
	return files
end

return runShards
