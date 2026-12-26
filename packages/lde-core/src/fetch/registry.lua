--- The registry of lde. The client is made when it is needed for the first time, as most commands never do.
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const config = require("lde-core.home.config")
const dirs = require("lde-core.home.dirs")

const git2 = util.lazy(|| -> require("git2-sys"))

const getRegistry = util.lazy(function()
	return require("lde-registry").new({
		dirFn = || -> path.join(dirs.getDir(), "registry"),
		url = config().registry,
		git = git2 --[[@as fun(): lde.Registry.Git]],
		decodeJson = json.decode,
		raise = errors.raise,
	})
end) --[[@as fun(): lde.Registry]]

const registry = {}

---@return string
function registry.getRegistryDir() return getRegistry():getDir() end

--- Gets what is new, if the local copy is old. If something is not in there, it looks for changes by itself.
---@param isNewestNeeded boolean? # For commands which look for new versions.
function registry.syncRegistry(isNewestNeeded) getRegistry():sync(isNewestNeeded) end

---@param name string
---@return lde.Portfile?
---@return string? err
function registry.lookupRegistryPackage(name) return getRegistry():lookup(name) end

---@param portfile lde.Portfile
---@param version string? # Or a range. By default the newest one.
---@return string version
---@return string? commit
---@return string? git
---@return string? branch
---@return string? archive # Instead of the ones before, for a package which is an archive.
---@return string? sha256
function registry.resolveRegistryVersion(portfile, version) return getRegistry():resolveVersion(portfile, version) end

---@param name string
---@return string? err
function registry.validatePackageName(name) return require("lde-registry.name")(name) end

return registry
