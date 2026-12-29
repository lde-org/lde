--- Everything a package depends on. A package is known by its alias, and there is only one of each. The files of
--- all packages are downloaded at the same time, and what a package depends on is added as soon as that is known.
const errors = require("lde-core.base.error")
const console = require("lde-core.base.console")
const progress = require("lde-core.base.progress")
const download = require("lde-core.fetch.download")
const http = require("lde-core.fetch.http")
const features = require("lde-core.package.features")
const display = require("lde-core.install.display")
const pin = require("lde-core.package.pin")
const Scheduler = require("lde-core.install.scheduler")
const prefetchLuajit = require("lde-core.native.prefetch")
const sources = require("lde-core.install.source")

---@class lde.install.Node
---@field alias string # Its name in target/, and for `require`.
---@field entry lde.Dependency # With the features everybody asks for.
---@field source lde.install.Source
---@field registryName string? # In the registry, if that is where it is from.
---@field isWanted boolean # Not if it is optional, and no feature turns it on. Then it is only in the lockfile.
---@field state "loading" | "waiting" | "building" | "done"
---@field dependencies table<string, lde.Dependency>? # As soon as they are known.
---@field package lde.Package? # As soon as it is not "loading".
---@field error string? # Why it could not be downloaded.
---@field isNew boolean? # It was not in target/ before.
---@field build lde.build.Deferred? # While it is "building".
---@field timing timings.Handle?
---@field activity lde.Activity?

---@class lde.install.Graph
---@field nodes lde.install.Node[]
---@field private downloads integer
---@field private scheduler lde.install.Scheduler
---@field private byAlias table<string, lde.install.Node>
---@field private baseDir string
---@field private pinned table<string, lde.Dependency>
---@field private conflicts table<string, true> # Of which the user knows.
---@field private isLocked boolean?
---@field private isOnlyResolved boolean? # Nothing is built.
---@field private batch lde.fetch.Batch
---@field private postponed lde.install.Node[]
const Graph = {}
Graph.__index = Graph

---@param package lde.Package
---@param pinned table<string, lde.Dependency> # From the lockfile.
---@param isLocked boolean? # Whether all of them have to be in there.
---@return lde.install.Graph
function Graph.new(package, pinned, isLocked)
	const nodes, byAlias = {}, {} ---@type lde.install.Node[], table<string, lde.install.Node>
	return setmetatable({
		nodes = nodes,
		downloads = 0,
		scheduler = Scheduler.new(nodes, byAlias, package:getModulesDir()),
		byAlias = byAlias,
		baseDir = package.dir,
		pinned = pinned, conflicts = {},
		isLocked = isLocked,
		batch = download.batch(),
		postponed = {},
	}, Graph)
end

--- It becomes the name of a file in target/, and any package may have chosen it.
---@param alias string
local function checkAlias(alias)
	if ("/" .. alias):find("[/\\]%.") or alias:find("^[/\\]") or alias:find(":", 1, true) or alias == "" then
		errors.raise("Invalid name of a dependency: '" .. alias .. "'")
	end
end

---@param node lde.install.Node
---@param requested string[]?
---@return boolean hasNew
local function addFeatures(node, requested)
	const flags, seen = {}, {} ---@type string[], table<string, true>
	const known = node.entry.features or {}
	for _, list in ipairs({ known, requested or {} }) do
		for _, flag in ipairs(list) do
			if not seen[flag] then flags[#flags + 1] = flag end
			seen[flag] = true
		end
	end
	if #flags == #known then return false end

	table.sort(flags)
	-- The entry may be a part of a manifest, which stays as it is.
	const entry = {} ---@type lde.Dependency
	for field, value in pairs(node.entry) do entry[field] = value end
	entry.features = flags
	node.entry = entry
	return true
end

---@private
---@param alias string
---@param entry lde.Dependency
---@param baseDir string # Of the package which depends on it.
---@param isWanted boolean
---@return lde.install.Node? # If there is more to do for it.
function Graph:add(alias, entry, baseDir, isWanted)
	checkAlias(alias)
	const locked = self.pinned[alias]
	if self.isLocked and not entry.path and (not locked or entry.commit and entry.commit ~= locked.commit) then
		errors.raise("Lockfile is out of date: '" .. alias .. "' is not pinned. Run `lde sync` to update it.")
	end
	const isFromRegistry = entry.version and not (entry.path or entry.git or entry.archive or entry.luarocks)
	const registryName = isFromRegistry and (entry.name or alias) or nil
	entry = pin(entry, locked)
	const source = sources.create(alias, entry, baseDir)

	const known = self.byAlias[alias]
	if not known then
		const node = { alias = alias, entry = entry, source = source, registryName = registryName, isWanted = isWanted, state = "loading" } ---@type lde.install.Node
		self.byAlias[alias] = node
		table.insert(self.nodes, node)
		return node
	end

	-- A package of the registry stays the same one when its repository moves.
	const isSame = known.source.key == source.key or registryName ~= nil and known.registryName == registryName
	if not isSame and not (known.source.satisfies and known.source:satisfies(entry)) then
		-- LuaRocks installs several versions of a rock, and the program gets one of them. What is asked for closer to the
		-- project comes first here, so that one stays.
		if not (entry.luarocks and known.entry.luarocks) then
			errors.raise("Conflicting sources for dependency '" .. alias .. "':\n  " .. known.source.key .. "\n  " .. source.key)
		end
		if not self.conflicts[alias] then
			console.warning(("Rocks need different versions of '%s'. %s is used, and %s is not"):format(alias, known.source.key:gsub("^luarocks:", ""), (source.key:gsub("^luarocks:", ""))))
		end
		self.conflicts[alias] = true
	end
	if not isWanted then return nil end
	const hasNewFeatures = addFeatures(known, entry.features)
	if not known.isWanted then
		known.isWanted = true
		return known
	end
	if hasNewFeatures and known.dependencies then self:addDependencies(known) end
	return nil
end

--- What a package asks for itself counts more than what its dependencies ask for. So all of its own come first, and
--- only then those of them. They are sorted, so that the result is the same everywhere.
---@private
---@param dependencies table<string, lde.Dependency>
---@param baseDir string
---@param enabled table<string, true> # Which of the optional ones.
function Graph:addAll(dependencies, baseDir, enabled)
	const aliases, added = {}, {} ---@type string[], lde.install.Node[]
	for alias in pairs(dependencies) do aliases[#aliases + 1] = alias end
	table.sort(aliases)
	for _, alias in ipairs(aliases) do
		const entry = assert(dependencies[alias])
		added[#added + 1] = self:add(alias, entry, baseDir, not entry.optional or enabled[alias] == true)
	end
	for _, node in ipairs(added) do self:advance(node) end
end

--- Adds what a package depends on. Again, if a feature was turned on which needs more.
---@private
---@param node lde.install.Node
function Graph:addDependencies(node)
	const package = node.package
	const enabled = package and features.enabledDependencies((features.of(package)), node.entry.features) or {}
	self:addAll(node.dependencies or {}, package and package.dir or self.baseDir, enabled)
end

--- The others are still installed, so that all failures are reported at once.
---@param node lde.install.Node
---@param err string
local function fail(node, err)
	node.error = err
	display.hide(node)
end

---@private
---@param node lde.install.Node
function Graph:findDependencies(node)
	node.dependencies = node.source:dependencies()
	if not node.dependencies then return end
	if not self.isOnlyResolved and node.source:needsCompiler() then prefetchLuajit(http.getBatch()) end
	self:addDependencies(node)
end

--- Goes on with a package as far as that is possible without its files.
---@private
---@param node lde.install.Node
function Graph:advance(node)
	const source = node.source
	const metadata = source:metadata()
	if node.isWanted and not node.dependencies then self:findDependencies(node) end
	if metadata then
		self.batch:add(metadata.url, metadata.file, function(err)
			if err and not metadata.isOptional then return fail(node, "Failed to download " .. metadata.url .. ": " .. err) end
			self:advance(node)
		end)
		-- Of a repository, nothing can be downloaded before its commit is known. A rock comes at the same time.
		if metadata.isOptional then return end
	end
	if not node.isWanted or node.state ~= "loading" then return end

	const content = source:content()
	if content then
		display.show(node, "downloading")
		self.batch:add(content.url, content.file, function(err)
			if err then return fail(node, "Failed to download " .. content.url .. ": " .. err) end
			self:open(node)
		end)
	elseif source:isFetched() then
		self:open(node)
	elseif not metadata then
		-- To clone blocks everything else, also downloads which are running.
		table.insert(self.postponed, node)
	end
end

---@private
---@param node lde.install.Node
function Graph:open(node)
	if node.state ~= "loading" or node.error then return end
	const source = node.source
	if not source:isFetched() then
		self.downloads += 1
		const isDone, err = source:fetch(display.show(node, "downloading"))
		if not isDone then return fail(node, err or "unknown error") end
	end

	const package, err = source:open()
	if not package then errors.raise("Failed to load dependency '" .. node.alias .. "': " .. (err or "unknown error")) end
	node.package, node.state = package, "waiting"
	if not node.dependencies then
		node.dependencies = package:readConfig().dependencies or {}
		self:addDependencies(node)
	end
	if self.isOnlyResolved then display.hide(node) else self.scheduler:build() end
end

--- Downloads and builds everything. What could not be downloaded has an `error` after that.
---@param dependencies table<string, lde.Dependency>
---@param enabled table<string, true> # Which of the optional ones.
function Graph:load(dependencies, enabled)
	self:addAll(dependencies, self.baseDir, enabled)
	const scheduler = self.scheduler
	local node ---@type lde.install.Node?
	repeat
		self.batch:run(function()
			scheduler:poll()
			progress.tick()
		end)
		node = table.remove(self.postponed)
		if node then self:open(node) end
	until not node
	self.batch:close()
	if not self.isOnlyResolved then self.scheduler:finish() end
end

--- Like `load`, but builds nothing and leaves target/ alone. Files are downloaded, as only they say what a package needs.
---@param dependencies table<string, lde.Dependency>
---@param enabled table<string, true>
function Graph:resolve(dependencies, enabled)
	self.isOnlyResolved = true
	self:load(dependencies, enabled)
end

---@return boolean
function Graph:hasChanged() return self.downloads > 0 or self.scheduler.changes > 0 end

--- Ends what still runs, after an error.
function Graph:abort()
	self.batch:close()
	self.scheduler:abort()
end

return Graph
