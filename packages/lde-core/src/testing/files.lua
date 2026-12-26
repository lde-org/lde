--- Which test files there are, and where they run from.
const fs = require("fs")
const path = require("path")
const env = require("env")
const ffi = require("ffi")
const json = require("json")

const stamp = require("lde-core.build.stamp")
const teal = require("lde-core.language.teal")

const files = {}

--- Records size/mtime/hash of every file under tests/ so the copy refreshes only on real change, mirroring build.lua's build-input stamping.
const TEST_STAMP_FILE = ".lde-tests-stamp"
local TEST_STAMP_VERSION = 1

---@param testDir string
---@param stored table<string, lde.StampFile>
---@return boolean hasChanged
---@return table<string, lde.StampFile> current
local function checkTestsInputs(testDir, stored)
	const entries = {}
	for rel in fs.scan(testDir, "**") do
		entries[rel:gsub("\\", "/")] = path.join(testDir, rel)
	end
	return stamp.check(entries, stored)
end

--- Makes the tests available as target/tests, so that they can require each other.
---@param package lde.Package
---@param testDir string
---@return string testsDir # Where they are run from.
function files.expose(package, testDir)
	-- Expose tests/ at target/tests: symlink for pure-Lua, copy for build-script packages (a symlink could be wiped by build output), stamped so edits are never served stale but unchanged runs don't re-copy.
	local targetTestsDir = path.join(package:getModulesDir(), "tests")
	local testsDir = testDir -- where the runner scans and executes from
	if teal.hasSource(testDir) then
		if fs.islink(targetTestsDir) then
			fs.delete(targetTestsDir)
		elseif fs.exists(targetTestsDir) then
			fs.rmdir(targetTestsDir)
		end
		teal.compileDir(testDir, targetTestsDir)
		testsDir = targetTestsDir
	elseif package:hasBuildScript() then
		local stampPath = path.join(targetTestsDir, TEST_STAMP_FILE)
		const stored = stamp.read(stampPath, TEST_STAMP_VERSION)
		local hasChanged, current = checkTestsInputs(testDir, stored)
		if hasChanged or not fs.exists(targetTestsDir) then
			if fs.islink(targetTestsDir) then
				fs.delete(targetTestsDir)
			elseif fs.exists(targetTestsDir) then
				fs.rmdir(targetTestsDir)
			end
			fs.copy(testDir, targetTestsDir)
			fs.write(stampPath, json.encode({ version = TEST_STAMP_VERSION, files = current }))
		end
	elseif not fs.exists(targetTestsDir) then
		fs.mklink(testDir, targetTestsDir)
	elseif not fs.islink(targetTestsDir) then
		-- A real dir left from a source-language run: replace with a symlink so pure-Lua tests run from source.
		fs.rmdir(targetTestsDir)
		fs.mklink(testDir, targetTestsDir)
	end
	return testsDir
end

---@param package lde.Package
---@param testsDir string
---@param filters string[]? # Files, directories or patterns.
---@return string[]
function files.select(package, testsDir, filters)
	const testDir = package:getTestDir()
	local testFiles = {}
	for testFile in fs.scan(testsDir, "**" .. path.separator .. "*.test.lua") do
		testFiles[#testFiles + 1] = testFile
	end

	if filters and #filters > 0 then
		-- Fresh list: monorepo `lde test` shares one filters table across packages, each resolving it against its own tests/ dir.
		const globs = {}
		-- Map any .tl filter onto the compiled .lua name: test files execute as compiled Lua.
		for _, filter in ipairs(filters) do
			globs[#globs + 1] = (filter:gsub("%.tl$", ".lua"))
		end

		for i, filter in ipairs(globs) do
			const first = filter:sub(1, 1)
			-- Project-relative when explicitly rooted ("./", "/", "C:\") or pointing at a real file; else it stays a glob under tests/.
			const resolved = path.resolve(env.cwd(), filter)
			if first == "." or first == "/" or (ffi.os == "Windows" and filter:match("^%a:\\")) or fs.exists(resolved) then
				const rel = path.relative(testDir, resolved)
				if rel and not rel:match("^%.%.") then
					globs[i] = rel == "." and "*" or rel
				end
			end
		end
		const filtered = {}
		for _, relPath in ipairs(testFiles) do
			for _, glob in ipairs(globs) do
				if string.find(relPath, fs.globToPattern(glob)) then
					filtered[#filtered + 1] = relPath
					break
				end
			end
		end
		testFiles = filtered
	end
	return testFiles
end

return files
