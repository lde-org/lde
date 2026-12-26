--- `lde test --coverage`: which lines of a package the tests ran.
const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")

const coverage = {}

---@param covered number
---@param executable number
local function percentOf(covered, executable)
	return executable > 0 ? covered / executable * 100 : 0
end

---@class lde.CoverageFileRow
---@field file string # display path (src/...)
---@field executable number
---@field covered number
---@field percent number

---@class lde.CoverageReport
---@field package string
---@field files lde.CoverageFileRow[] # sorted worst-first
---@field totalExecutable number
---@field totalCovered number
---@field percent number

--- Modules run from target/<name>, the built copy of src/. They are shown as src/, the worst first.
---@param pkg lde.Package
---@param collected lde.Coverage
---@return lde.CoverageReport
local function makeReport(pkg, collected)
	const built = pkg:getTargetDir() .. path.separator
	const report = { package = pkg:getName(), files = {}, totalExecutable = 0, totalCovered = 0, percent = 0 } ---@type lde.CoverageReport
	for index, found in ipairs(collected:compute()) do
		local file = found.file
		if file:sub(1, #built) == built then file = path.join(pkg:getSrcDir(), file:sub(#built + 1)) end
		report.files[index] = {
			-- With forward slashes on every platform.
			file = ((path.relative(pkg:getDir(), file) or file):gsub("\\", "/")),
			executable = found.executable,
			covered = found.covered,
			percent = percentOf(found.covered, found.executable),
		}
		report.totalExecutable += found.executable
		report.totalCovered += found.covered
	end
	report.percent = percentOf(report.totalCovered, report.totalExecutable)
	table.sort(report.files, function(a, b)
		if a.percent ~= b.percent then return a.percent < b.percent end
		return a.file < b.file
	end)
	return report
end

---@param width integer # Of the numbers.
---@param name string
---@param counted { covered: number, executable: number, percent: number }
---@return string[]
local function makeRow(width, name, counted)
	const color = counted.percent >= 90 ? "green" : counted.percent >= 70 ? "yellow" : "red"
	const lines = ("%" .. width .. "d / %" .. width .. "d lines"):format(counted.covered, counted.executable)
	return { ansi.colorize(color, ("%5.1f%%"):format(counted.percent)), ansi.colorize("gray", lines), name }
end

---@param report lde.CoverageReport
local function printReport(report)
	print()
	if #report.files == 0 then
		console.warning("No source files were loaded, so there is no coverage")
		return
	end
	const width = #tostring(report.totalExecutable)
	const rows = {} ---@type string[][]
	for index, file in ipairs(report.files) do rows[index] = makeRow(width, file.file, file) end
	if #rows > 1 then
		rows[#rows + 1] = makeRow(width, ansi.colorize("bold", "all of " .. report.package), {
			covered = report.totalCovered, executable = report.totalExecutable, percent = report.percent,
		})
	end
	console.table(rows)
end

--- Prints what is known about the coverage of a package.
---@param pkg lde.Package
---@param results lde.TestResults
---@return lde.CoverageReport? # Nothing if something else than lde ran the tests.
function coverage.show(pkg, results)
	if results.coverage then
		const report = makeReport(pkg, results.coverage)
		printReport(report)
		return report
	end
	const external = results.external
	if external?.coverageSummary then
		print("\n" .. external.coverageSummary)
	elseif external and not external.hasCoverage then
		console.warning("These tests are not run by busted, so there is no coverage")
	end
	return nil
end

---@param reports lde.CoverageReport[]
---@param jsonPath string
function coverage.write(reports, jsonPath)
	local totalExecutable, totalCovered = 0, 0
	for _, report in ipairs(reports) do
		totalExecutable += report.totalExecutable
		totalCovered += report.totalCovered
	end
	const content = json.encode({
		version = 1,
		totalExecutable = totalExecutable,
		totalCovered = totalCovered,
		percent = percentOf(totalCovered, totalExecutable),
		packages = reports,
	})
	if not fs.write(jsonPath, content) then errors.raise("Failed to write " .. jsonPath) end
	console.success("Wrote " .. console.path(jsonPath), "coverage")
end

return coverage
