--- Keeps account of what is in target/: whether the last install is still good, and what has to leave.
const fs = require("fs")
const path = require("path")
const util = require("util")

const build = require("lde-core.build")
const packages = require("lde-core.package")
const toolchain = require("lde-core.native.toolchain")
const version = require("lde-core.base.version")

const target = {}

--- The hash of all that can change an install. Below it, a line for each path dependency, also indirect ones, with its
--- name and its lde.json, as those count as well.
const INSTALLED_FILE = ".installed"

--- What the last install has put there. Other things are in target/ too: the package itself, dependencies of its
--- tests, modules of rocks.
const RUNTIME_FILE = ".runtime-deps"

---@class lde.install.Local
---@field alias string
---@field manifest string

---@param package lde.Package
---@param locals lde.install.Local[]
---@return string
local function getHash(package, locals)
	const parts = {
		fs.read(package:getLockfilePath()) or "", version, fs.read(package:getConfigPath()) or "", toolchain.getTargetKey(),
	}
	for _, found in ipairs(locals) do parts[#parts + 1] = fs.read(found.manifest) or "" end
	return util.hash(table.concat(parts, "\n"))
end

---@param package lde.Package
---@return string? hash
---@return lde.install.Local[] locals
local function read(package)
	const text = fs.read(path.join(package:getModulesDir(), INSTALLED_FILE)) or ""
	const hash, rest = text:match("^([^\n]+)\n(.*)$")
	const locals = {} ---@type lde.install.Local[]
	for alias, manifest in (rest or ""):gmatch("([^\t\n]+)\t([^\n]+)") do locals[#locals + 1] = { alias = alias, manifest = manifest } end
	return hash, locals
end

--- What is built is a copy, which can be older than its source, or than something else it was made from.
---@param found lde.install.Local
---@param place string
---@return boolean
local function isStale(found, place)
	if fs.islink(place) then return false end
	const dependency = packages.open(path.dirname(found.manifest))
	return not dependency or build.isStale(dependency, place)
end

--- The packages which it needs to run, also indirect ones, by their names in target/.
---@param package lde.Package
---@return table<string, true>? # nil if nothing says so.
function target.getInstalled(package)
	const text = fs.read(path.join(package:getModulesDir(), RUNTIME_FILE))
	if not text then return nil end
	const names = {} ---@type table<string, true>
	for alias in text:gmatch("[^\n]+") do names[alias] = true end
	return names
end

--- Whether there is nothing to do. Every `lde run` asks this, so it has to be quick.
---@param package lde.Package
---@param dependencies table<string, lde.Dependency>
---@param enabled table<string, true> # Which of the optional ones.
---@return boolean
function target.isCurrent(package, dependencies, enabled)
	const hash, locals = read(package)
	if not hash or not fs.exists(package:getLockfilePath()) or hash ~= getHash(package, locals) then return false end
	-- Indirect ones are links into the cache as well, which the user may have deleted.
	const installed = target.getInstalled(package) or {}
	for alias in pairs(installed) do
		if not fs.exists(path.join(package:getModulesDir(), alias)) then return false end
	end
	for alias, entry in pairs(dependencies) do
		if (not entry.optional or enabled[alias]) and not fs.exists(path.join(package:getModulesDir(), alias)) then return false end
	end
	for _, found in ipairs(locals) do
		if installed[found.alias] and isStale(found, path.join(package:getModulesDir(), found.alias)) then return false end
	end
	return true
end

--- Notes that the install is done. The lockfile has to be written before.
---@param package lde.Package
---@param nodes lde.install.Node[]
---@param isAddition boolean # What was installed before is still there.
function target.write(package, nodes, isAddition)
	const locals, isKnown = {}, {} ---@type lde.install.Local[], table<string, true>
	---@param found lde.install.Local
	local function add(found)
		if isKnown[found.alias] then return end
		isKnown[found.alias] = true
		locals[#locals + 1] = found
	end
	for _, node in ipairs(nodes) do
		if node.entry.path and node.package then add({ alias = node.alias, manifest = node.package:getConfigPath() }) end
	end
	if isAddition then
		for _, found in ipairs((select(2, read(package)))) do add(found) end
	end
	const lines = { getHash(package, locals) } ---@type string[]
	for _, found in ipairs(locals) do lines[#lines + 1] = found.alias .. "\t" .. found.manifest end
	fs.write(path.join(package:getModulesDir(), INSTALLED_FILE), table.concat(lines, "\n") .. "\n")
end

--- Adds to what `removeOthers` knows. An install that fails has put some of it there already.
---@param package lde.Package
---@param nodes lde.install.Node[]
function target.remember(package, nodes)
	const file = path.join(package:getModulesDir(), RUNTIME_FILE)
	const known, names = fs.read(file) or "", {} ---@type string, string[]
	for _, node in ipairs(nodes) do
		if node.isWanted then names[#names + 1] = node.alias .. "\n" end
	end
	fs.write(file, known .. table.concat(names))
	-- The user may go back to the lde.json of the last good install, and that must not count as done.
	fs.delete(path.join(package:getModulesDir(), INSTALLED_FILE))
end

--- Removes what the package does not need any more, or not for this target. It would become a part of each bundle.
---@param package lde.Package
---@param nodes lde.install.Node[]
function target.removeOthers(package, nodes)
	const isWanted, names = { [package:getName()] = true }, {} ---@type table<string, true>, string[]
	for _, node in ipairs(nodes) do
		if node.isWanted then
			isWanted[node.alias] = true
			names[#names + 1] = node.alias
		end
	end
	const file = path.join(package:getModulesDir(), RUNTIME_FILE)
	for alias in (fs.read(file) or ""):gmatch("[^\n]+") do
		if not isWanted[alias] and not alias:find("[/\\]") and alias:sub(1, 1) ~= "." then
			const place = path.join(package:getModulesDir(), alias)
			if fs.islink(place) or fs.isfile(place) then
				fs.delete(place)
			elseif require("lde-core.build.rock").isRock(place) then
				require("lde-core.build.rock").remove(place)
			else
				fs.rmdir(place)
			end
		end
	end
	table.sort(names)
	fs.write(file, table.concat(names, "\n") .. "\n")
end

return target
