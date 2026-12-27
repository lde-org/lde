--- Packages with a build.lua which were downloaded are built once for all projects of a user, and linked from there.
--- What is worked on is built in its project.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const compiler = require("lde-core.native.compiler")
const dirs = require("lde-core.home.dirs")
const features = require("lde-core.package.features")
const link = require("lde-core.build.link")
const record = require("lde-core.build.record")
const toolchain = require("lde-core.native.toolchain")

const shared = {}

--- To be increased when a build.lua makes something else of the same inputs than before.
const VERSION = "3"

--- What compilers and build tools read by themselves.
const VARIABLES = {
	"CFLAGS", "CPPFLAGS", "CXXFLAGS", "LDFLAGS", "CXX", "PKG_CONFIG_PATH", "CMAKE_PREFIX_PATH", "SDKROOT",
	"MACOSX_DEPLOYMENT_TARGET", "IPHONEOS_DEPLOYMENT_TARGET",
}

--- Where the dependencies of a package really are, as its build may keep their paths.
---@param package lde.Package
---@param modulesDir string
---@return string[]? # nil if one of them belongs to the project, and may change.
local function describeDependencies(package, modulesDir)
	const enabled = features.enabledDependencies((features.of(package)), package:getFeatures())
	const found = {} ---@type string[]
	for alias, info in pairs(package:getDependencies()) do
		if not info.optional or enabled[alias] then
			const source = link.getSource(path.join(modulesDir, alias))
			if not source or not dirs.isShared(source) then return nil end
			found[#found + 1] = alias .. "=" .. source
		end
	end
	table.sort(found)
	return found
end

--- Finds the directory a package is built in, whose name says all that the build depends on. That may be another one
--- after somebody else has built it, as only then it is known which variables matter.
---@param package lde.Package
---@param dest string # Where the project wants it.
---@return (fun(): string)? # nil if it cannot be shared.
function shared.find(package, dest)
	-- A rock is built as its rockspec says, whatever else is in it.
	if package.rock or not package:hasBuildScript() or not dirs.isShared(package:getDir()) then return nil end
	const dependencies = describeDependencies(package, path.dirname(dest))
	if not dependencies then return nil end

	const flags = {} ---@type string[]
	for index, flag in ipairs(package:getFeatures()) do flags[index] = flag end
	table.sort(flags)
	const parts = { VERSION, package:getDir(), toolchain.getTargetKey(), compiler.describe(toolchain.getCCBin()),
		table.concat(flags, ","), table.concat(dependencies, "\n") }
	for _, name in ipairs(VARIABLES) do parts[#parts + 1] = name .. "=" .. (env.var(name) or "") end

	const base, name = table.concat(parts, "\n\n"), dirs.sanitize(package:getName())
	return function()
		local key = base
		while true do
			const dir = path.join(dirs.getBuildsDir(), name .. "-" .. util.hash(key))
			-- One for other values is still used by other projects, so this one goes next to it.
			const changed = record.findChangedVariables(dir)
			if not changed then return dir end
			key ..= "\n\n" .. changed
		end
	end
end

---@class lde.build.SharedJob: lde.build.Deferred
---@field getDir fun(): string # Where it is, once it is done.

--- Builds in the shared directory, or waits for another process which does. That never blocks: this one may have
--- builds of its own which the other one waits for.
---@param select fun(): string
---@param isBuilt fun(dir: string): boolean
---@param start fun(dir: string): lde.build.Deferred? # Raises an error if it fails.
---@return lde.build.SharedJob
function shared.build(select, isBuilt, start)
	local held, job, failure ---@type fs.Lock?, lde.build.Deferred?, unknown
	local hasStarted, dir = false, select()
	fs.mkdirAll(path.dirname(dir))
	return {
		getDir = || -> dir,
		poll = function()
			if not hasStarted then
				held = held or fs.lock(dir, { timeout = 0 })
				if not held then return nil end
				const chosen = select()
				if chosen ~= dir then
					-- Who had the lock has built it for other variables.
					held:unlock()
					held, dir = nil, chosen
					return nil
				end
				hasStarted = true
				if isBuilt(dir) then return true end
				const isStarted, result = pcall(start, dir)
				if isStarted then job = result else failure = result end
			end
			return not job or job.poll()
		end,
		finalize = function()
			local isDone, err = failure == nil, failure and require("lde-core.base.error").message(failure)
			if job then isDone, err = job.finalize() end
			if held then held:unlock() end
			return isDone or nil, err
		end,
	}
end

return shared
