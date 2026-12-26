--- A package: a directory with an lde.json or a rockspec. This is only what it says about itself. What is done
--- with it is in the layers above: build, install, compile.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const features = require("lde-core.package.features")
const Lockfile = require("lde-core.package.lockfile")
const manifest = require("lde-core.package.manifest")

---@class lde.Package
---@field dir string
---@field rock lde.Rock? # If it was opened from a rockspec.
---@field features string[]? # Which feature flags are on. See `setFeatures`.
---@field private cachedConfig lde.Package.Config?
---@field private cachedConfigMtime number?
const Package = {}
Package.__index = Package

---@param dir string
---@param rock lde.Rock?
---@return lde.Package
function Package.new(dir, rock)
	return setmetatable({ dir = dir, rock = rock }, Package)
end

function Package:getDir() return self.dir end

function Package:getBuildScriptPath() return path.join(self.dir, "build.lua") end


function Package:getModulesDir() return path.join(self.dir, "target") end

function Package:getTargetDir() return path.join(self:getModulesDir(), self:getName()) end

function Package:getSrcDir() return path.join(self.dir, "src") end

function Package:getTestDir() return path.join(self.dir, "tests") end

function Package:getConfigPath() return manifest.pathIn(self.dir) end

function Package:getLockfilePath() return path.join(self.dir, "lde.lock") end

--- Records the feature flags enabled for this package, as resolved from the
--- dependency entry that pulled it in plus the platform's own flags. Set by the
--- installer; a package built outside an install (`lde compile` on itself) has
--- none recorded and falls back to the platform flags alone.
---@param flags string[]
function Package:setFeatures(flags) self.features = flags end

--- The feature flags enabled for this package, sorted.
---@return string[]
function Package:getFeatures()
	return features.ofPackage(self)
end

function Package:hasBuildScript()
	return self.rock ~= nil or fs.exists(self:getBuildScriptPath())
end

---@return lde.Package.Config
function Package:readConfig()
	if self.rock then return self.rock:readConfig() end
	local configPath = self:getConfigPath()

	const s = fs.stat(configPath)
	if not s then
		errors.raise("Could not read lde.json: " .. configPath)
	end ---@cast s -nil

	if self.cachedConfig and self.cachedConfigMtime == s.modifyTime then
		return self.cachedConfig
	end

	local content = fs.read(configPath)
	if not content then
		errors.raise("Could not read lde.json: " .. configPath)
	end ---@cast content -nil

	const newConfig, err = manifest.decode(content, configPath)
	if not newConfig then errors.raise(err) end ---@cast newConfig -nil
	self.cachedConfig = newConfig
	self.cachedConfigMtime = s.modifyTime

	return newConfig
end

--- Reload the manifest from disk, bypassing the mtime cache.
---@return lde.Package.Config
function Package:reloadConfig()
	self.cachedConfig, self.cachedConfigMtime = nil, nil
	return self:readConfig()
end

---@return lde.Lockfile?
function Package:readLockfile()
	return Lockfile.open(self:getLockfilePath())
end

function Package:__tostring()
	return "Package(" .. self.dir .. ")"
end

--- Merges a lockfile entry onto its config entry: lock pins (commit, resolved
--- URLs) win, config-only fields (version for registry deps, optional, features)
--- fill the gaps. The lock entry can't replace the config entry wholesale — a
--- registry dep's version is only in lde.json, so makeNode would lose the
--- source type and fail to classify it.
---
--- The one exception is a commit spelled out in lde.json: that is the user's
--- explicit pin, so it outranks the commit a lockfile records. A lockfile left
--- behind by an older lde can pin a different commit (see
--- Package:updateDependencies and install/resolve.applyLock); without this the
--- manifest would be silently bypassed, since every consumer — install, update,
--- tree, outdated — reads dependencies through here.
---@param depInfo lde.Dependency
---@param lockedEntry lde.Dependency
local function mergeLockedEntry(depInfo, lockedEntry)
	---@type lde.Dependency
	local merged = {}
	for k, v in pairs(depInfo) do merged[k] = v end
	for k, v in pairs(lockedEntry) do
		if v ~= nil then merged[k] = v end
	end
	if depInfo.commit and merged.commit ~= depInfo.commit then
		merged.commit = depInfo.commit
	end
	return merged
end

--- Overlays lockfile pins onto a set of config dependency entries.
--- A lockfile whose pins don't match the manifest's current declarations must
--- not override them: the dep re-resolves from lde.json and the next install
--- rewrites the lockfile (see Lockfile:isStale). Without a usable lockfile the
--- manifest entries are returned as-is.
---@param self lde.Package
---@param deps table<string, lde.Dependency>
---@param config lde.Package.Config
---@return table<string, lde.Dependency>
local function mergedWithLockfile(self, deps, config)
	local lockfile = self:readLockfile()
	if not lockfile or lockfile:isStale(config) then return deps end

	-- Prefer locked versions (which have pinned commits) over lde.json, but
	-- preserve config-only flags (optional, features) that aren't stored in
	-- the lockfile.
	local merged = {}
	for name, depInfo in pairs(deps) do
		local lockedEntry = lockfile:getDependency(name)
		if lockedEntry then
			merged[name] = mergeLockedEntry(depInfo, lockedEntry)
		else
			merged[name] = depInfo
		end
	end
	return merged
end

function Package:getDependencies()
	const config = self:readConfig()
	return mergedWithLockfile(self, config.dependencies or {}, config)
end

function Package:getDevDependencies()
	const config = self:readConfig()
	return mergedWithLockfile(self, config.devDependencies or {}, config)
end

function Package:getName()
	return self:readConfig().name
end

return Package
