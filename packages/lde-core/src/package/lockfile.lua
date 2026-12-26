--- lde.lock: which commit, archive or version each dependency was installed from.
const fs = require("fs")
const util = require("util")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")

---@class lde.Lockfile.Raw
---@field version "1"
---@field manifestHash string? # Of the dependencies which lde.json had then.
---@field dependencies table<string, lde.Dependency>

---@class lde.Lockfile
---@field path string
---@field raw lde.Lockfile.Raw
const Lockfile = {}
Lockfile.__index = Lockfile

--- A broken one is like none: the next install writes it again.
---@param file string
---@return lde.Lockfile?
function Lockfile.open(file)
	const raw = json.read(file)
	if not raw then return nil end
	if raw.version ~= "1" or type(raw.dependencies) ~= "table" then
		if raw.version ~= nil and raw.version ~= "1" then
			errors.raise("Unsupported lockfile version: " .. tostring(raw.version))
		end
		return nil
	end
	return setmetatable({ path = file, raw = raw --[[@as lde.Lockfile.Raw]] }, Lockfile)
end

---@param file string
---@param dependencies table<string, lde.Dependency>
---@return lde.Lockfile
function Lockfile.new(file, dependencies)
	return setmetatable({ path = file, raw = { version = "1", dependencies = json.asOrdered(dependencies) } }, Lockfile)
end

---@return boolean isWritten
function Lockfile:save()
	return fs.write(self.path, json.encode(self.raw))
end

---@return table<string, lde.Dependency>
function Lockfile:getDependencies()
	return self.raw.dependencies
end

---@param name string
---@return lde.Dependency?
function Lockfile:getDependency(name)
	return self.raw.dependencies[name]
end

---@alias lde.Lockfile.ManifestHashInput { dependencies: table<string, lde.Dependency>?, devDependencies: table<string, lde.Dependency>?, features: lde.FeatureDeclarations? }

--- Tells hashes from those of lde 0.11 and older, which depended on the order and the comments in lde.json.
const HASH_PREFIX = "2:"

--- Of all that changes what gets installed.
---@param config lde.Lockfile.ManifestHashInput
---@return string
function Lockfile.manifestHash(config)
	return HASH_PREFIX .. util.hash(json.encode({
		dependencies = config.dependencies or {},
		devDependencies = config.devDependencies or {},
		features = config.features or {},
	}))
end

---@param hash string
function Lockfile:setManifestHash(hash)
	self.raw.manifestHash = hash
end

--- Whether lde.json asks for something else by now. What such a lockfile says must not be used.
---@param config lde.Lockfile.ManifestHashInput
---@return boolean
function Lockfile:isStale(config)
	const hash = self.raw.manifestHash
	if not hash or hash:sub(1, #HASH_PREFIX) == HASH_PREFIX then return hash ~= Lockfile.manifestHash(config) end
	-- An update of lde must not update all dependencies, too. So an old lockfile counts if it has all of them.
	for _, list in ipairs({ config.dependencies or {}, config.devDependencies or {} }) do
		for alias in pairs(list) do
			if not self.raw.dependencies[alias] then return true end
		end
	end
	return false
end

return Lockfile
