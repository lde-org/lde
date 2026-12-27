--- Builds packages while others are still downloaded. Several builds run at the same time, but a package waits
--- for those it depends on, as its build may use them.
const fs = require("fs")
const path = require("path")

const sleep = require("util.system").sleep

const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const timings = require("lde-core.base.timings")
const features = require("lde-core.package.features")
const build = require("lde-core.build")
const display = require("lde-core.install.display")

const POLL_MILLISECONDS = 2

---@class lde.install.Scheduler
---@field changes integer # How many packages were built, or were not there before.
---@field private nodes lde.install.Node[]
---@field private byAlias table<string, lde.install.Node>
---@field private modulesDir string
const Scheduler = {}
Scheduler.__index = Scheduler

---@param nodes lde.install.Node[] # These may become more.
---@param byAlias table<string, lde.install.Node>
---@param modulesDir string
---@return lde.install.Scheduler
function Scheduler.new(nodes, byAlias, modulesDir)
	return setmetatable({ nodes = nodes, byAlias = byAlias, modulesDir = modulesDir, changes = 0 }, Scheduler)
end

--- Whether all that a package depends on is built, also what is behind something that did not wait itself.
---@private
---@param node lde.install.Node
---@param seen table<string, boolean>
---@return boolean
function Scheduler:hasDependencies(node, seen)
	for alias in pairs(node.dependencies or {}) do
		const needed = self.byAlias[alias]
		if needed and needed.isWanted and not seen[alias] then
			seen[alias] = true
			if needed.state ~= "done" or not self:hasDependencies(needed, seen) then return false end
		end
	end
	return true
end

---@private
---@param node lde.install.Node
---@return boolean
function Scheduler:isReady(node)
	const rock = assert(node.package).rock
	-- Its rockspec lists all it is made of. Any other backend may use what its dependencies built.
	return rock ~= nil and rock:isBuiltin() or self:hasDependencies(node, { [node.alias] = true })
end

---@private
---@param node lde.install.Node
---@param hasBuilt boolean?
function Scheduler:complete(node, hasBuilt)
	node.state = "done"
	if hasBuilt or node.isNew then self.changes += 1 end
	timings.finish(node.timing)
	display.hide(node, hasBuilt and "Built " .. node.alias or nil)
	display.count(self.nodes)
end

---@private
---@param node lde.install.Node
function Scheduler:start(node)
	const package = assert(node.package)
	package:setFeatures(features.enabledFlags((features.of(package)), node.entry.features))

	const target = path.join(self.modulesDir, node.alias)
	node.isNew = not fs.exists(target)
	-- It may lead to another commit, or to the source that this dependency had before.
	if not node.entry.path and fs.islink(target) then fs.delete(target) end

	if package:hasBuildScript() then display.show(node, "building") end
	node.state = "building"
	node.timing = timings.start("build " .. node.alias, "build")
	const hasBuilt, deferred = build.run(package, target, { async = true })
	node.build = deferred
	if not deferred then self:complete(node, hasBuilt) end
end

--- Starts all builds which do not have to wait.
function Scheduler:build()
	local hasStarted = true
	while hasStarted do
		hasStarted = false
		for _, node in ipairs(self.nodes) do
			if node.state == "waiting" and self:isReady(node) then
				self:start(node)
				hasStarted = true
			end
		end
	end
end

--- Looks after the builds which are running.
---@return boolean isBusy
function Scheduler:poll()
	local isBusy, hasFinished = false, false
	for _, node in ipairs(self.nodes) do
		const job = node.build
		if job and job.poll() == nil then
			isBusy = true
		elseif job then
			node.build = nil
			const isDone, err = job.finalize()
			if not isDone then errors.raise("Build failed for '" .. node.alias .. "': " .. tostring(err)) end
			self:complete(node, true)
			hasFinished = true
		end
	end
	if hasFinished then self:build() end
	return isBusy or hasFinished
end

--- Packages which depend on each other all wait. One without a build script does not really need the others, so
--- it goes first if there is one.
---@private
---@return lde.install.Node?
function Scheduler:findInCircle()
	local first ---@type lde.install.Node?
	for _, node in ipairs(self.nodes) do
		-- What waits for a package that could not be downloaded is not in a circle.
		if node.error then return nil end
		if node.state == "waiting" then
			if not assert(node.package):hasBuildScript() then return node end
			first = first or node
		end
	end
	return first
end

--- Waits until everything is built.
function Scheduler:finish()
	while true do
		while self:poll() do
			sleep(POLL_MILLISECONDS)
			progress.tick()
		end
		const node = self:findInCircle()
		if not node then return end
		self:start(node)
		self:build()
	end
end

--- After an error. A build which is left alone would go on to write, and its lock belongs to this process: the
--- next install would wait for it.
function Scheduler:abort()
	for _, node in ipairs(self.nodes) do
		const job = node.build
		if job then
			while job.poll() == nil do sleep(POLL_MILLISECONDS) end
			-- The first error is the one that is reported.
			pcall(job.finalize)
			node.build = nil
		end
	end
end

return Scheduler
