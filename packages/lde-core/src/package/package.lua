--- A package: a directory with an lde.json or a rockspec. This is only what it says about itself. What is done
--- with it is in the layers above: build, install, compile.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const features = require("lde-core.package.features")
const Lockfile = require("lde-core.package.lockfile")
const manifest = require("lde-core.package.manifest")
const pin = require("lde-core.package.pin")

---@class lde.Package
---@field dir string
---@field rock lde.Rock? # If it was opened from a rockspec.
---@field features string[]? # The flags which the install turned on.
---@field private config lde.Package.Config?
---@field private configTime number?
const Package = {}
Package.__index = Package

---@param dir string
---@param rock lde.Rock?
---@return lde.Package
function Package.new(dir, rock)
	return setmetatable({ dir = dir, rock = rock }, Package)
end

function Package:getDir() return self.dir end

function Package:getSrcDir() return path.join(self.dir, "src") end

function Package:getTestDir() return path.join(self.dir, "tests") end

--- Where it and its dependencies are installed.
function Package:getModulesDir() return path.join(self.dir, "target") end

function Package:getTargetDir() return path.join(self:getModulesDir(), self:getName()) end

function Package:getBuildScriptPath() return path.join(self.dir, "build.lua") end

function Package:getConfigPath() return manifest.pathIn(self.dir) end

function Package:getLockfilePath() return path.join(self.dir, "lde.lock") end

function Package:getName() return self:readConfig().name end

---@param flags string[]
function Package:setFeatures(flags) self.features = flags end

---@return string[]
function Package:getFeatures() return features.ofPackage(self) end

---@return boolean
function Package:hasBuildScript()
	return self.rock ~= nil or fs.exists(self:getBuildScriptPath())
end

--- Read again only if the file changed.
---@return lde.Package.Config
function Package:readConfig()
	if self.rock then return self.rock:readConfig() end
	const file = self:getConfigPath()
	const stat = fs.stat(file)
	if self.config and stat and self.configTime == stat.modifyTime then return self.config end

	const content = stat and fs.read(file)
	if not stat or not content then errors.raise("Could not read lde.json: " .. file) end
	const config, err = manifest.decode(content, file)
	if not config then errors.raise(err) end
	self.config, self.configTime = config, stat.modifyTime
	return config
end

--- For after a write, as two writes can have the same time.
---@return lde.Package.Config
function Package:reloadConfig()
	self.config, self.configTime = nil, nil
	return self:readConfig()
end

---@return lde.Lockfile?
function Package:readLockfile()
	return Lockfile.open(self:getLockfilePath())
end

---@private
---@param declared table<string, lde.Dependency>?
---@return table<string, lde.Dependency>
function Package:withPins(declared)
	const lockfile = self:readLockfile()
	if not declared or not lockfile or lockfile:isStale(self:readConfig()) then return declared or {} end
	const pinned = {} ---@type table<string, lde.Dependency>
	for alias, dependency in pairs(declared) do pinned[alias] = pin(dependency, lockfile:getDependency(alias)) end
	return pinned
end

---@return table<string, lde.Dependency>
function Package:getDependencies() return self:withPins(self:readConfig().dependencies) end

---@return table<string, lde.Dependency>
function Package:getDevDependencies() return self:withPins(self:readConfig().devDependencies) end

return Package
