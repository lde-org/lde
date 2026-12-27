--- Keeps account of what is in target/: whether the last install is still good, and what has to leave.
const fs = require("fs")
const path = require("path")
const util = require("util")

const build = require("lde-core.build")
const packages = require("lde-core.package")
const rocks = require("lde-core.build.rock")
const toolchain = require("lde-core.native.toolchain")
const version = require("lde-core.base.version")

const target = {}

--- The hash of all that can change an install. Below it, a line for each lde.json of a path dependency, as those
--- count as well.
const INSTALLED_FILE = ".installed"

--- What the last install has put there. Other things are in target/ too: the package itself, dependencies of its
--- tests, modules of rocks.
const RUNTIME_FILE = ".runtime-deps"

---@param package lde.Package
---@param manifests string[]
---@return string
local function getHash(package, manifests)
	const parts = {
		fs.read(package:getLockfilePath()) or "", version, fs.read(package:getConfigPath()) or "", toolchain.getTargetKey(),
	}
	for _, manifest in ipairs(manifests) do parts[#parts + 1] = fs.read(manifest) or "" end
	return util.hash(table.concat(parts, "\n"))
end

---@param package lde.Package
---@return string? hash
---@return string[] manifests
local function read(package)
	const text = fs.read(path.join(package:getModulesDir(), INSTALLED_FILE)) or ""
	const hash, rest = text:match("^([^\n]+)\n(.*)$")
	const manifests = {} ---@type string[]
	for line in (rest or ""):gmatch("[^\n]+") do manifests[#manifests + 1] = line end
	return hash, manifests
end

--- What is built from a build.lua is a copy, which can be older than its source.
---@param package lde.Package
---@param entry lde.Dependency
---@param place string
---@return boolean
local function isStale(package, entry, place)
	if not entry.path then return false end
	const dir = path.resolve(package:getDir(), path.normalize(entry.path))
	if not fs.exists(path.join(dir, "build.lua")) then return false end
	const dependency = packages.open(dir)
	return not dependency or build.isStale(dependency, place)
end

--- Whether there is nothing to do. Every `lde run` asks this, so it has to be quick.
---@param package lde.Package
---@param dependencies table<string, lde.Dependency>
---@param enabled table<string, true> # Which of the optional ones.
---@return boolean
function target.isCurrent(package, dependencies, enabled)
	const hash, manifests = read(package)
	if not hash or not fs.exists(package:getLockfilePath()) or hash ~= getHash(package, manifests) then return false end
	-- Indirect ones are links into the cache as well, which the user may have deleted.
	for alias in (fs.read(path.join(package:getModulesDir(), RUNTIME_FILE)) or ""):gmatch("[^\n]+") do
		if not fs.exists(path.join(package:getModulesDir(), alias)) then return false end
	end
	for alias, entry in pairs(dependencies) do
		const place = path.join(package:getModulesDir(), alias)
		if (not entry.optional or enabled[alias]) and (not fs.exists(place) or isStale(package, entry, place)) then
			return false
		end
	end
	return true
end

--- Notes that the install is done. The lockfile has to be written before.
---@param package lde.Package
---@param nodes lde.install.Node[]
---@param isAddition boolean # What was installed before is still there.
function target.write(package, nodes, isAddition)
	const manifests, isKnown = {}, {} ---@type string[], table<string, true>
	---@param manifest string
	local function add(manifest)
		if isKnown[manifest] then return end
		isKnown[manifest] = true
		manifests[#manifests + 1] = manifest
	end
	if isAddition then
		for _, manifest in ipairs((select(2, read(package)))) do add(manifest) end
	end
	for _, node in ipairs(nodes) do
		if node.entry.path and node.package then add(node.package:getConfigPath()) end
	end
	const hash = getHash(package, manifests)
	fs.write(path.join(package:getModulesDir(), INSTALLED_FILE), hash .. "\n" .. table.concat(manifests, "\n") .. "\n")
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
			elseif rocks.isRock(place) then
				rocks.remove(place)
			else
				fs.rmdir(place)
			end
		end
	end
	table.sort(names)
	fs.write(file, table.concat(names, "\n") .. "\n")
end

return target
