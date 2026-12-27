--- Starts the programs which a rock wants to run. They are code of somebody else, like a build.lua: the user has to allow
--- it, and the system locks them in.
const fs = require("fs")
const path = require("path")
const util = require("util")

const confinement = require("lde-core.build.confinement")
const dirs = require("lde-core.home.dirs")
const inputs = require("lde-core.build.inputs")
const link = require("lde-core.build.link")
const origin = require("lde-core.build.origin")
const permission = require("lde-core.build.permission")
const sandbox = require("lde-core.sandbox")

---@class lde.build.RockLauncher
---@field executable string? # An lde to lock things in with. nil if it is too old for that.
---@field private package lde.Package
---@field private rockContext lde.build.RockContext
---@field private getPolicy fun(): lde.sandbox.Policy
const Launcher = {}
Launcher.__index = Launcher

--- What is in the directory of the modules, but no packages of the user: these may be private. Only one of the user itself
--- may see them.
---@param modulesDir string
---@param isOwn boolean
---@return string[]
local function getReadableModules(modulesDir, isOwn)
	const found = { path.join(modulesDir, ".tree"), path.join(modulesDir, ".luarocks") } ---@type string[]
	for entry in fs.readdir(modulesDir) or || -> nil do
		const place = path.join(modulesDir, entry.name)
		const source = link.getSource(place) or fs.realpath(place) or place
		-- What was built of a downloaded package is a link to where all projects share it.
		const isForeign = fs.islink(place) and dirs.isShared(source) or not fs.islink(place) and not fs.exists(path.join(place, inputs.STAMP_FILE))
		if entry.name:sub(1, 1) ~= "." and (isOwn or isForeign) then found[#found + 1] = source end
	end
	return found
end

---@param package lde.Package
---@param rockContext lde.build.RockContext
---@return lde.build.RockLauncher
function Launcher.new(package, rockContext)
	const executable = require("lde-core.build.worker").find()
	const self = setmetatable({ executable = executable, package = package, rockContext = rockContext }, Launcher)
	self.getPolicy = util.lazy(function()
		const outputDir, modulesDir = rockContext.outputDir, rockContext.modulesDir
		const readable = getReadableModules(modulesDir, origin.of(package) == nil)
		readable[#readable + 1] = rockContext.shims?.dir
		for _, dir in ipairs(rockContext.externalDirs) do readable[#readable + 1] = dir end
		return confinement.forTools({
			packageDir = rockContext.rock.dir, outDir = outputDir, cacheDir = path.dirname(rockContext.stageDir),
			temporaryDir = self:getTemporaryDir(), executable = assert(executable), readable = readable,
		}, {})
	end)
	return self
end

--- Is removed after the build.
---@return string
function Launcher:getTemporaryDir()
	const dir = path.join(self.rockContext.outputDir, ".lde-tmp")
	fs.mkdirAll(dir)
	return dir
end

---@class lde.build.RockProgram
---@field actions lde.build.Action[] # What the user has to allow. With "net", it gets the network.
---@field variables table<string, string>
---@field writable string[]? # Besides the directories of the rock.

--- How to start a program. Raises an error if the user does not allow it.
---@param wanted lde.build.RockProgram
---@return lde.build.Launch
---@return lde.sandbox.Policy?
function Launcher:prepare(wanted)
	const executable = self.executable
	permission.require(self.package, wanted.actions, executable ~= nil)
	if not executable or not sandbox.isSupported() then return { variables = wanted.variables } end

	const base = self.getPolicy()
	const visible, write, read = {}, {}, {} ---@type table<string, string>, string[], string[]
	for name, value in pairs(base.variables or {}) do visible[name] = value end
	for name, value in pairs(wanted.variables) do visible[name] = value end
	for _, list in ipairs({ base.write, wanted.writable or {} }) do
		for _, place in ipairs(list) do write[#write + 1] = place end
	end
	local hasNetwork = false
	for _, action in ipairs(wanted.actions) do hasNetwork = hasNetwork or action == "net" end
	for _, list in ipairs({ base.read, hasNetwork and confinement.NETWORK or {} }) do
		for _, place in ipairs(list) do read[#read + 1] = place end
	end
	const policy = { write = write, read = read, shared = base.shared, hasNetwork = hasNetwork, variables = visible } ---@type lde.sandbox.Policy
	const how = {} ---@type lde.build.Launch
	function how.wrap(program, args) return sandbox.wrap(executable, policy, program, args) end
	return how, policy
end

return Launcher
