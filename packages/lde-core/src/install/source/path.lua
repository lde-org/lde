--- A directory of this machine.
const path = require("path")

const Package = require("lde-core.package")

---@class lde.install.PathSource
---@field key string
---@field private dir string
---@field private entry lde.Dependency
const PathSource = {}
PathSource.__index = PathSource

---@param _ string
---@param entry lde.Dependency
---@param baseDir string
---@return lde.install.PathSource
function PathSource.create(_, entry, baseDir)
	const dir = path.resolve(baseDir, assert(entry.path))
	return setmetatable({ key = "path:" .. dir, dir = dir, entry = entry }, PathSource)
end

function PathSource:metadata() return nil end

function PathSource:dependencies() return nil end

function PathSource:needsCompiler() return false end

---@return boolean
function PathSource:isFetched() return true end

---@return lde.install.File?
function PathSource:content() return nil end

---@param _ lde.Activity?
---@return boolean? isDone
---@return string? err
function PathSource:fetch(_) return true end

---@return lde.Package?
---@return string? err
function PathSource:open() return Package.open(self.dir, self.entry.rockspec) end

---@return lde.Dependency
function PathSource:lock()
	return { path = self.entry.path, rockspec = self.entry.rockspec }
end

return PathSource
