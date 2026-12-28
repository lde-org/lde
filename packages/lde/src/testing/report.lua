--- Shows the results of tests: a line for each file, and everything about what failed.
const ansi = require("ansi")
const path = require("path")
const format = require("tui.format")
const Progress = require("tui.progress")
const Terminal = require("tui.terminal")

const console = require("lde-core.base.console")
const progress = require("lde-core.base.progress")
const verbosity = require("lde-core.base.verbosity")
const errorsnippet = require("lde.util.errorsnippet")
const moduleHint = require("lde.util.module-hint")

--- A test which takes longer gets its time shown.
const SLOW_MS = 100

---@class lde.testing.Report
---@field passed integer
---@field failed integer
---@field skipped integer
---@field packages integer # Tested among others.
---@field private isAfterFailure boolean
---@field private startedAt number
---@field live tui.Progress
const Report = {}
Report.__index = Report

function Report.new()
	return setmetatable({
		passed = 0, failed = 0, skipped = 0, packages = 0, isAfterFailure = false, startedAt = progress.now(), live = Progress.new(Terminal.new("stdout")),
	}, Report)
end

---@param mark "✓"|"✗"|"-"
---@param text string
---@param detail string?
local function line(mark, text, detail)
	const color = mark == "✓" and "green" or mark == "✗" and "red" or "yellow"
	print(ansi.colorize(color, mark) .. " " .. text .. (detail and "  " .. ansi.colorize("gray", detail) or ""))
end

---@param pkg lde.Package
---@param testDir string
---@param err string
---@param file string
local function printError(pkg, testDir, err, file)
	if not errorsnippet.printError(pkg:getDir(), err, path.join(testDir, file)) then
		print("    " .. err:gsub("\n", "\n    "))
	end
	const hint = moduleHint(err, pkg:getDir())
	if hint then print("    " .. ansi.colorize("cyan", "hint") .. ": " .. hint) end
end

---@private
---@param pkg lde.Package
---@param file lde.TestFileResult
---@param isListed boolean # Show the tests that passed as well.
---@param prefix string?
function Report:printFile(pkg, file, isListed, prefix)
	const testDir = pkg:getTestDir()
	if self.isAfterFailure then print() end
	local tests, skipped, milliseconds, hasFailed = 0, 0, 0, file.error ~= nil
	for _, result in ipairs(file.results) do
		if result.skipped then skipped += 1 else tests += 1 end
		milliseconds += result.ms or 0
		if not result.ok then hasFailed = true end
	end

	self.isAfterFailure = hasFailed

	const facts = { console.count(tests, "test") }
	if skipped > 0 then facts[#facts + 1] = skipped .. " skipped" end
	if milliseconds >= SLOW_MS then facts[#facts + 1] = format.duration(milliseconds / 1000) end
	line(hasFailed and "✗" or "✓", (prefix and ansi.colorize("gray", prefix .. " ") or "") .. file.file,
		not file.error and table.concat(facts, "  ") or nil)

	for _, result in ipairs(file.results) do
		const time = result.ms and result.ms >= SLOW_MS and format.duration(result.ms / 1000) or nil
		if not result.ok then
			io.write("  ")
			line("✗", result.name, time)
			printError(pkg, testDir, result.error or "unknown error", file.file)
		elseif isListed then
			io.write("  ")
			line(result.skipped and "-" or "✓", result.name, result.skipped and "skipped" or time)
		end
	end
	if file.error then printError(pkg, testDir, file.error, file.file) end
end

--- Shows that something still runs.
---@param label string
---@param finished integer
---@param total integer
function Report:running(label, finished, total)
	self.live:summarize(label, { done = finished, total = total })
end

function Report:tick()
	self.live:tick()
end

--- What the runner calls for each file.
---@param pkg lde.Package
---@return lde.TestReporter
function Report:reporter(pkg)
	return {
		onTick = function() self.live:tick() end,
		onFile = function(file, output, finished, total)
			self.live:above(function()
				io.write(output)
				self:printFile(pkg, file, total == 1 or verbosity.isVerbose)
				io.flush()
			end)
			if finished < total then self:running("Testing", finished, total) else self.live:close() end
		end,
	}
end

--- Counts the results of a package.
---@param results lde.TestResults
function Report:add(results)
	self.passed += results.total - results.failures
	self.failed += results.failures
	self.skipped += results.skipped
end

--- Shows all results of a package at once.
---@param pkg lde.Package
---@param results lde.TestResults
---@param output string?
function Report:package(pkg, results, output)
	self.live:above(function()
		io.write(output or "")
		if results.external then
			const exitCode = results.external.exitCode
			line(exitCode == 0 and "✓" or "✗", pkg:getName(), exitCode ~= 0 and "exit code " .. exitCode or nil)
		elseif results.error then
			line("✗", pkg:getName())
			print("    " .. results.error)
		elseif #results.files == 0 then
			line("-", pkg:getName(), "no tests found")
		end
		for _, file in ipairs(results.files) do
			self:printFile(pkg, file, verbosity.isVerbose, pkg:getName())
		end
		io.flush()
	end)
end

--- The last line.
function Report:finish()
	self.live:close()
	const counts = {} ---@type string[]
	if self.failed > 0 then counts[1] = ansi.colorize("red", self.failed .. " failed") end
	if self.passed > 0 or self.failed == 0 then counts[#counts + 1] = self.passed .. " passed" end
	if self.skipped > 0 then counts[#counts + 1] = self.skipped .. " skipped" end
	const place = self.packages > 0 and " in " .. console.count(self.packages, "package") or ""
	print()
	line(self.failed > 0 and "✗" or "✓", table.concat(counts, ", ") .. place, format.duration(progress.now() - self.startedAt))
end

return Report
