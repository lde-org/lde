--- How long lde, LuaRocks and Lux take to install the same rocks, and how much memory they need for that.
const ansi = require("ansi")
const env = require("env")
const fs = require("fs")
const harness = require("harness")
const path = require("path")
const process = require("process")
const bytes = require("tui").format.bytes

---@class bench.Case
---@field label string
---@field rock string
---@field warmups integer
---@field runs integer
---@field isCold boolean # Whether the tree is removed before each run.

const CASES = {
	{ label = "busted (cold)", rock = "busted", warmups = 0, runs = 5, isCold = true },
	{ label = "busted (warm)", rock = "busted", warmups = 2, runs = 10, isCold = false },
	{ label = "luafilesystem (C)", rock = "luafilesystem", warmups = 0, runs = 5, isCold = true },
} ---@type bench.Case[]

const TOOLS = { "lde", "luarocks", "lx" }
const LIMIT_SECONDS = 600
const WIDTH = 22

---@class bench.Summary
---@field seconds number
---@field peak number? # Resident memory in bytes, only on Linux.

---@param tool string
---@param tree string
---@param case bench.Case
---@return string[]
local function getArguments(tool, tree, case)
	const args = { "--tree", tree, "install", (tool == "lde" and "rocks:" or "") .. case.rock }
	-- Otherwise it asks before it installs the same thing again.
	if tool == "lx" and not case.isCold then table.insert(args, 1, "--no-prompt") end
	return args
end

---@param values number[]
---@return number
local function getMedian(values)
	table.sort(values)
	const middle = #values / 2
	const upper = values[math.floor(middle) + 1] or 0
	return #values % 2 == 1 and upper or ((values[middle] or 0) + upper) / 2
end

---@param tool string
---@param tree string
---@param case bench.Case
---@return bench.Summary?
local function measure(tool, tree, case)
	const times, peaks = {}, {} ---@type number[], number[]
	for run = 1 - case.warmups, case.runs do
		if case.isCold then fs.rmdir(tree) end
		const result = harness.exec(tool, getArguments(tool, tree, case), { seconds = LIMIT_SECONDS })
		if result.code ~= 0 then
			print(ansi.colorize("red", ("%s, %s: %s"):format(tool, case.label, result.isTimeout and "took too long" or result.errors)))
			return nil
		end
		if run > 0 then
			times[#times + 1] = result.seconds
			if result.peak then peaks[#peaks + 1] = result.peak end
		end
	end
	return { seconds = getMedian(times), peak = peaks[1] and getMedian(peaks) or nil }
end

---@param words string[]
local function row(words)
	const cells = {} ---@type string[]
	for index, word in ipairs(words) do cells[index] = (index == 1 and "%-12s" or "%" .. WIDTH .. "s"):format(word) end
	print(table.concat(cells))
end

-- It takes minutes, also if a file or a pipe gets the output.
io.stdout:setvbuf("line")
const titles = { "" } ---@type string[]
for _, case in ipairs(CASES) do titles[#titles + 1] = case.label end
print("The median of all runs, and the most memory:")
row(titles)

-- One after the other, as they would disturb each other.
harness.each(TOOLS, 1, function(tool)
	if process.exec(tool, { "--version" }) ~= 0 then return end
	const dir = path.join(env.tmpdir(), "lde-benchmark-" .. tool)
	const times, peaks = { tool }, { "" } ---@type string[], string[]
	for _, case in ipairs(CASES) do
		const summary = measure(tool, path.join(dir, "tree"), case)
		times[#times + 1] = summary and ("%.3f s"):format(summary.seconds) or "-"
		peaks[#peaks + 1] = summary?.peak and bytes(summary.peak) or "-"
	end
	fs.rmdir(dir)
	row(times)
	row(peaks)
end)
