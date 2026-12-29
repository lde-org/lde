--- Installs what a package depends on into its target/.
const fs = require("fs")
const path = require("path")
const util = require("util")

const Lockfile = require("lde-core.package.lockfile")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const dirs = require("lde-core.home.dirs")
const features = require("lde-core.package.features")
const progress = require("lde-core.base.progress")
const target = require("lde-core.install.target")

-- At most starts, everything is installed already.
const getGraph = util.lazy(|| -> require("lde-core.install.graph"))

const install = {}

---@class lde.install.Options
---@field isLocked boolean? # Everything has to be in the lockfile.
---@field isSilent boolean? # The caller tells about it.

---@class lde.install.Result
---@field count integer # Of packages, indirect ones as well.
---@field hasChanged boolean
---@field isCached boolean # Nothing had to be looked at.

--- Without the optional ones which no feature turns on.
---@param nodes lde.install.Node[]
---@return integer
local function countWanted(nodes)
	local total = 0
	for _, node in ipairs(nodes) do
		if node.isWanted then total += 1 end
	end
	return total
end

--- The lockfile, if it is about the lde.json of now.
---@param package lde.Package
---@param isLocked boolean?
---@return lde.Lockfile?
local function openLockfile(package, isLocked)
	const lockfile = package:readLockfile()
	if not lockfile or not lockfile:isStale(package:readConfig()) then return lockfile end
	if isLocked then
		errors.raise("Lockfile is out of date: lde.json dependencies changed since it was written. Run `lde sync` to update it.")
	end
	return nil
end

---@param graph lde.install.Graph
local function reportFailures(graph)
	const failures = {} ---@type string[]
	for _, node in ipairs(graph.nodes) do
		if node.error then failures[#failures + 1] = "  - " .. node.alias .. ": " .. node.error end
	end
	if #failures == 0 then return end
	errors.raise("Failed to install " .. console.count(#failures, "package") .. ":\n" .. table.concat(failures, "\n"))
end

---@param node lde.install.Node
---@return lde.Dependency
local function lockEntry(node)
	const entry, locked = node.entry, node.source:lock()
	const luarocks = entry.luarocks ~= node.alias and entry.luarocks or nil
	locked.name = entry.name or luarocks
	locked.optional, locked.features = entry.optional, entry.features
	-- A dependency which is built has no lde.json in target/ to find that out.
	if node.package then locked.exclude = features.excludes((features.of(node.package)), entry.features) end
	return locked
end

--- Entries which this install was not about stay, like those of the dev dependencies.
---@param package lde.Package
---@param known lde.Lockfile?
---@param nodes lde.install.Node[]
local function writeLockfile(package, known, nodes)
	const entries, dirsWithPath = {}, {} ---@type table<string, lde.Dependency>, string[]
	for alias, entry in pairs(known and known:getDependencies() or {}) do entries[alias] = entry end
	for relative in pairs(known?.raw.paths or {}) do
		dirsWithPath[#dirsWithPath + 1] = path.resolve(package:getDir(), path.normalize(relative))
	end
	for _, node in ipairs(nodes) do
		entries[node.alias] = lockEntry(node)
		const found = node.entry.path and node.package
		if found and not dirs.isShared(found:getDir()) then dirsWithPath[#dirsWithPath + 1] = found:getDir() end
	end
	const lockfile = Lockfile.new(package:getLockfilePath(), entries)
	lockfile:setManifestHash(Lockfile.manifestHash(package:readConfig()))
	lockfile:setPaths(dirsWithPath)
	lockfile:save()
end

---@param package lde.Package
---@param dependencies table<string, lde.Dependency>
---@param enabled table<string, true>
---@param options lde.install.Options?
---@param isAddition boolean # To what is in target/ already.
---@return lde.install.Result
local function run(package, dependencies, enabled, options, isAddition)
	const startedAt = progress.now()
	-- What was downloaded, like a tool, does not say whom the user trusts.
	require("lde-core.build.permission").setTrusted(not dirs.isShared(package:getDir()) and package:readConfig().trusted or {})
	const lockfile = openLockfile(package, options?.isLocked)
	fs.mkdirAll(package:getModulesDir())
	require("lde-core.install.own-modules")(package:getModulesDir())

	const graph = getGraph().new(package, lockfile and lockfile:getDependencies() or {}, options?.isLocked)
	const timings = require("lde-core.base.timings")
	const timing = timings.start("resolve " .. package:getName(), "download")
	const isDone, err = pcall(graph.load, graph, dependencies, enabled)
	timings.finish(timing)
	if not isDone then graph:abort() end
	progress.clear()
	if not isAddition then target.remember(package, graph.nodes) end
	if not isDone then error(err, 0) end
	reportFailures(graph)

	if not isAddition then target.removeOthers(package, graph.nodes) end
	writeLockfile(package, lockfile, graph.nodes)
	target.write(package, graph.nodes, isAddition)
	if graph:hasChanged() and not options?.isSilent then
		console.status("Installed " .. console.count(countWanted(graph.nodes), "package"), require("tui.format").duration(progress.now() - startedAt))
	end
	return { count = countWanted(graph.nodes), hasChanged = graph:hasChanged(), isCached = false }
end

--- Installs what the package needs to run, unless that is done already. Its own build script then knows which of its
--- features are on.
---@param package lde.Package
---@param options lde.install.Options?
---@return lde.install.Result
function install.dependencies(package, options)
	const definitions, defaults = features.of(package)
	package:setFeatures(features.enabledFlags(definitions, defaults))
	const enabled = features.enabledDependencies(definitions, defaults)
	const declared = package:readConfig().dependencies or {}
	if not options?.isLocked and target.isCurrent(package, declared, enabled) then
		local count = 0
		for alias, entry in pairs(declared) do
			if not entry.optional or enabled[alias] then count += 1 end
		end
		return { count = count, hasChanged = false, isCached = true }
	end
	return run(package, package:getDependencies(), enabled, options, false)
end

--- Installs what only its tests and its developers need.
---@param package lde.Package
---@param options lde.install.Options?
---@return lde.install.Result
function install.devDependencies(package, options)
	return run(package, package:getDevDependencies(), {}, options, true)
end

--- Brings the lockfile up to date with lde.json, and installs nothing.
---@param package lde.Package
function install.lock(package)
	const definitions, defaults = features.of(package)
	const requests = {
		{ package:getDependencies(), features.enabledDependencies(definitions, defaults) },
		{ package:getDevDependencies(), {} },
	} ---@type [table<string, lde.Dependency>, table<string, true>][]
	for _, request in ipairs(requests) do
		const lockfile = openLockfile(package)
		const graph = getGraph().new(package, lockfile and lockfile:getDependencies() or {})
		const isDone, err = pcall(graph.resolve, graph, request[1], request[2])
		if not isDone then graph:abort() end
		progress.clear()
		if not isDone then error(err, 0) end
		reportFailures(graph)
		writeLockfile(package, lockfile, graph.nodes)
	end
end

--- Installs something the package does not know about, like the program which runs its tests.
---@param package lde.Package
---@param dependencies table<string, lde.Dependency>
---@return lde.install.Result
function install.others(package, dependencies)
	return run(package, dependencies, {}, nil, true)
end

return install
