--- `lde test --coverage`: which lines of a package the tests ran.
const ansi = require("ansi")
const fs = require("fs")
const json = require("json")
const path = require("path")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")

const coverage = {}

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
function coverage.of(pkg, collected)
	local files, totalExecutable, totalCovered = collected:compute()

	local pkgDir = pkg:getDir()
	const targetPrefix = path.join("target", pkg:getName()) .. path.separator

	---@type lde.CoverageFileRow[]
	local rows = {}
	for _, f in ipairs(files) do
		local rel = path.relative(pkgDir, f.file) or f.file
		if rel:sub(1, #targetPrefix) == targetPrefix then
			rel = path.join("src", rel:sub(#targetPrefix + 1))
		end
		-- Forward slashes on every platform: path.relative/join use the OS separator.
		rel = rel:gsub("\\", "/")
		rows[#rows + 1] = {
			file = rel,
			executable = f.executable,
			covered = f.covered,
			percent = f.executable > 0 and f.covered / f.executable * 100 or 0,
		}
	end
	table.sort(rows, function(a, b)
		if a.percent ~= b.percent then return a.percent < b.percent end
		return a.file < b.file
	end)

	return {
		package = pkg:getName(),
		files = rows,
		totalExecutable = totalExecutable,
		totalCovered = totalCovered,
		percent = totalExecutable > 0 and totalCovered / totalExecutable * 100 or 0,
	}
end

---@param percent number
local function colored(percent)
	const color = percent >= 90 and "green" or percent >= 70 and "yellow" or "red"
	return ansi.colorize(color, ("%5.1f%%"):format(percent))
end

---@param report lde.CoverageReport
function coverage.print(report)
	print()
	if #report.files == 0 then
		console.warning("No source files were loaded, so there is no coverage")
		return
	end
	const width = #tostring(report.totalExecutable)
	---@param name string
	---@param covered number
	---@param executable number
	---@param percent number
	local function row(name, covered, executable, percent)
		return {
			colored(percent),
			ansi.colorize("gray", ("%" .. width .. "d / %" .. width .. "d lines"):format(covered, executable)),
			name,
		}
	end
	const rows = {} ---@type string[][]
	for _, file in ipairs(report.files) do
		rows[#rows + 1] = row(file.file, file.covered, file.executable, file.percent)
	end
	if #rows > 1 then
		rows[#rows + 1] = row(ansi.colorize("bold", "all of " .. report.package), report.totalCovered,
			report.totalExecutable, report.percent)
	end
	console.table(rows)
end

--- What luacov found, for a rockspec package.
---@param results lde.TestResults
function coverage.printExternal(results)
	if results.coverageSummary then
		print("\n" .. results.coverageSummary)
	elseif not results.coverageRan then
		console.warning("These tests are not run by busted, so there is no coverage")
	end
end

---@param reports lde.CoverageReport[]
---@param jsonPath string
function coverage.write(reports, jsonPath)
	local totalExecutable, totalCovered = 0, 0
	for _, r in ipairs(reports) do
		totalExecutable += r.totalExecutable
		totalCovered += r.totalCovered
	end
	const data = {
		version = 1,
		totalExecutable = totalExecutable,
		totalCovered = totalCovered,
		percent = totalExecutable > 0 and totalCovered / totalExecutable * 100 or 0,
		packages = reports,
	}
	const content = json.encode(data)
	if not content then
		errors.raise("Failed to encode the coverage")
	end
	if not fs.write(jsonPath, content) then
		errors.raise("Failed to write " .. jsonPath)
	end
	console.success("Wrote " .. console.path(jsonPath), "coverage")
end

return coverage
