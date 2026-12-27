--- How long lde, LuaRocks and Lux take to install the same rocks, and how much memory they need for that.
---
--- Each has a home of its own, so that nothing is in a cache which it did not put there itself. The Lua it installs for
--- is always 5.1, from this machine: `lx` compiles one if it finds none, which would be most of its time.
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
---@field runs integer
---@field state string # What is left of the run before: "nothing", "cache" or "installed".

const CASES = {
	{ label = "busted, first time", rock = "busted", runs = 5, state = "nothing" },
	{ label = "another project", rock = "busted", runs = 5, state = "cache" },
	{ label = "installed already", rock = "busted", runs = 10, state = "installed" },
	{ label = "luafilesystem (C)", rock = "luafilesystem", runs = 5, state = "nothing" },
} ---@type bench.Case[]

const TOOLS = { "lde", "luarocks", "lx" }
const LIMIT_SECONDS = 600
const WIDTH = 22

---@class bench.Summary
---@field seconds number
---@field peak number? # Resident memory in bytes, only on Linux.

---@param tool string
---@param tree string
---@param rock string
---@param state string
---@return string[]
local function getArguments(tool, tree, rock, state)
	-- With --tree, its caches would be in there as well. In a project they are where all projects have them.
	if tool == "lde" and state == "cache" then return { "-C", tree, "sync" } end
	if tool == "lde" then return { "--tree", tree, "install", "rocks:" .. rock } end
	if tool == "luarocks" then return { "--lua-version", "5.1", "--tree", tree, "install", rock } end
	-- Otherwise it asks before it installs the same thing again.
	return { "--no-prompt", "--lua-version", "5.1", "--tree", tree, "install", rock }
end

--- Where the three keep what they download and build.
---@param home string
---@return table<string, string>
local function getEnvironment(home)
	return {
		LDE_TRUST = "1", -- Nobody answers, and the others do not ask.
		HOME = home, LDE_HOME = path.join(home, ".lde"), XDG_CACHE_HOME = path.join(home, ".cache"),
		XDG_DATA_HOME = path.join(home, ".local", "share"), XDG_CONFIG_HOME = path.join(home, ".config"),
	}
end

--- Whether `lx` had to compile Lua. It puts that in the tree.
---@param tree string
---@return boolean
local function hasBuiltLua(tree) return fs.exists(path.join(tree, "5.1", ".lua")) end

---@param values number[]
---@return number
local function getMedian(values)
	table.sort(values)
	const middle = #values / 2
	const upper = values[math.floor(middle) + 1] or 0
	return #values % 2 == 1 and upper or ((values[middle] or 0) + upper) / 2
end

---@param tool string
---@param dir string
---@param case bench.Case
---@return bench.Summary?
local function measure(tool, dir, case)
	const home, tree = path.join(dir, "home"), path.join(dir, "tree")
	const times, peaks = {}, {} ---@type number[], number[]
	-- The first run fills what the others need.
	for run = case.state == "nothing" and 1 or 0, case.runs do
		if case.state ~= "installed" then fs.rmdir(tree) end
		if case.state == "nothing" then fs.rmdir(home) end
		fs.mkdirAll(home)
		if case.state == "cache" and tool == "lde" then
			fs.mkdirAll(path.join(tree, "src"))
			fs.write(path.join(tree, "lde.json"), ('{ "name": "another", "version": "0.1.0", "dependencies": { "%s": { "luarocks": "%s" } } }'):format(case.rock, case.rock))
		end
		const result = harness.exec(tool, getArguments(tool, tree, case.rock, case.state), {
			env = getEnvironment(home), seconds = LIMIT_SECONDS,
		})
		if result.code ~= 0 then
			print(ansi.colorize("red", ("%s, %s: %s"):format(tool, case.label, result.isTimeout and "took too long" or result.errors)))
			return nil
		end
		if case.state == "cache" and tool == "lde" and not fs.exists(path.join(tree, "target", case.rock)) then
			print(ansi.colorize("red", tool .. " installed nothing"))
			return nil
		end
		if hasBuiltLua(tree) then
			print(ansi.colorize("red", tool .. " found no Lua 5.1 and compiled one, so its time would not be fair. "
				.. "Install the development files of Lua 5.1, and pkg-config."))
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
		const summary = measure(tool, dir, case)
		times[#times + 1] = summary and ("%.3f s"):format(summary.seconds) or "-"
		peaks[#peaks + 1] = summary?.peak and bytes(summary.peak) or "-"
	end
	fs.rmdir(dir)
	row(times)
	row(peaks)
end)
