const fs = require("fs")
const json = require("json")
const util = require("util")

const safeJson = require("lde-core.base.json")
const errors = require("lde-core.base.error")

---@class lde.Lockfile.Raw
---@field version "1"
---@field manifestHash string? # hash of lde.json's dependency declarations; a mismatch means the pins are stale
---@field dependencies table<string, lde.Dependency>

---@class lde.Lockfile
---@field path string
---@field raw lde.Lockfile.Raw
const Lockfile = {}
Lockfile.__index = Lockfile

---@param p string
function Lockfile.open(p)
	local content = fs.read(p)
	if not content then
		return nil
	end

	-- A corrupt lockfile is treated as absent so the next install regenerates it instead of crashing every command on the package.
	const decoded = safeJson.decode(content)
	if not decoded then
		return nil
	end

	return setmetatable({ path = p, raw = decoded }, Lockfile)
end

---@param p string
---@param dependencies table<string, lde.Dependency>
function Lockfile.new(p, dependencies)
	return setmetatable({
		path = p,
		raw = {
			version = "1",
			dependencies = dependencies
		}
	}, Lockfile)
end

function Lockfile:save()
	local content = json.encode(self.raw)
	return fs.write(self.path, content)
end

function Lockfile:getVersion()
	return self.raw.version
end

function Lockfile:getDependencies()
	if self:getVersion() ~= "1" then
		errors.raise("Unsupported lockfile version: " .. tostring(self.raw.version))
	end
	return self.raw.dependencies
end

--- The manifest fields the lockfile hash covers. A full Config satisfies it; tests can pass only the declarations they compare.
---@alias lde.Lockfile.ManifestHashInput { dependencies: lde.Package.Config.Dependencies?, devDependencies: lde.Package.Config.Dependencies?, features: lde.Package.Config.FeatureDeclarations? }

--- Any change to `dependencies`, `devDependencies`, or `features` invalidates the lockfile's pins; `json.encode` sorts keys it hasn't decoded, so the hash is stable regardless of manifest key order.
---@param config lde.Lockfile.ManifestHashInput
function Lockfile.manifestHash(config)
	return util.hash(json.encode({
		dependencies = config.dependencies or {},
		devDependencies = config.devDependencies or {},
		features = config.features or {},
	}))
end

---@param hash string
function Lockfile:setManifestHash(hash)
	self.raw.manifestHash = hash
end

--- A stale lockfile must not pin resolution: a dep switched from git to registry
--- would keep installing the old source. Lockfiles written before the hash existed
--- count as stale, so they re-resolve once and get rewritten with a hash.
---@param config lde.Lockfile.ManifestHashInput
---@return boolean
function Lockfile:isStale(config)
	return self.raw.manifestHash ~= Lockfile.manifestHash(config)
end

---@param name string
---@return lde.Dependency?
function Lockfile:getDependency(name)
	return self:getDependencies()[name]
end

return Lockfile
