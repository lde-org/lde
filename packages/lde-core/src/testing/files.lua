--- Which test files there are, and where they run from.
const env = require("env")
const fs = require("fs")
const path = require("path")

const stamp = require("lde-core.build.stamp")
const teal = require("lde-core.language.teal")

const files = {}

--- What the copy of tests/ was made from.
const STAMP_FILE = ".lde-tests-stamp"

---@param place string
local function remove(place)
	if fs.islink(place) then fs.delete(place) else fs.rmdir(place) end
end

---@param testDir string
---@param copy string
local function copyIfChanged(testDir, copy)
	const current = stamp.check(path.join(copy, STAMP_FILE), "", testDir, stamp.listFiles(testDir, ""))
	if fs.exists(copy) and not current.hasChanged then return end
	remove(copy)
	fs.copy(testDir, copy)
	stamp.write(current)
end

--- Makes the tests available as target/tests, so that they can require each other.
---@param package lde.Package
---@return string testsDir # Where they are run from.
function files.expose(package)
	const testDir, exposed = package:getTestDir(), path.join(package:getModulesDir(), "tests")
	if teal.hasSource(testDir) then
		remove(exposed)
		teal.compileDir(testDir, exposed)
		return exposed
	end
	if package:hasBuildScript() then
		-- What the build writes would go through a link into the sources.
		copyIfChanged(testDir, exposed)
	elseif not fs.islink(exposed) then
		remove(exposed)
		fs.mklink(testDir, exposed)
	end
	return testDir
end

---@param relative string?
---@return boolean
local function isInside(relative)
	return relative ~= nil and not relative:match("^%.%.")
end

--- A filter may be a file, a directory, or a pattern for what is below the tests directory.
---@param testDir string
---@param filter string
---@return string pattern # For a file below the tests directory.
local function toPattern(testDir, filter)
	const place = path.resolve(env.cwd(), filter)
	const isPlace = filter:sub(1, 1) == "." or path.isAbsolute(filter) or fs.exists(place)
	const below = path.relative(testDir, place)
	local glob = filter
	if isPlace and fs.isdir(place) and isInside(path.relative(place, testDir)) then
		glob = "**"
	elseif isPlace and isInside(below) then
		glob = fs.isdir(place) and path.join(below, "**") or below
	end
	-- Teal runs as the Lua made of it.
	return fs.globToPattern((glob:gsub("%.tl$", ".lua")))
end

---@param package lde.Package
---@param testsDir string
---@param filters string[]
---@return string[] # Below the tests directory, sorted.
function files.select(package, testsDir, filters)
	const patterns = {} ---@type string[]
	for index, filter in ipairs(filters) do patterns[index] = toPattern(package:getTestDir(), filter) end

	const selected = {} ---@type string[]
	for file in fs.scan(testsDir, "**" .. path.separator .. "*.test.lua") do
		local isWanted = #patterns == 0
		for _, pattern in ipairs(patterns) do isWanted = isWanted or file:find(pattern) ~= nil end
		if isWanted then selected[#selected + 1] = file end
	end
	table.sort(selected)
	return selected
end

return files
