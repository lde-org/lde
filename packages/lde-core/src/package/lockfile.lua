--- lde.lock: which commit, archive or version each dependency was installed from.
const fs = require("fs")
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")

---@class lde.Lockfile.Raw
---@field version "1"
---@field manifestHash string? # Of the dependencies which lde.json had then.
---@field dependencies table<string, lde.Dependency>
---@field paths table<string, string>? # The same hash for packages with a `path`, by their directory as seen from here.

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

--- Only what others get from it, so without its dev dependencies.
---@param dir string
---@return string? # nil if there is no lde.json.
local function hashOfPath(dir)
	const config = json.read(path.join(dir, "lde.json"))
	return config and Lockfile.manifestHash({
		dependencies = config.dependencies, features = config.features,
	} --[[@as lde.Lockfile.ManifestHashInput]]) or nil
end

--- Notes what packages with a `path` ask for. Unlike others, they change without a new commit.
---@param dirs string[]
function Lockfile:setPaths(dirs)
	const base, paths = path.dirname(self.path), {} ---@type string, table<string, string>
	for _, dir in ipairs(dirs) do
		-- From another drive there is no way that is the same on every machine.
		const relative = path.relative(base, dir)
		if not path.isAbsolute(relative) then paths[relative:gsub("\\", "/")] = hashOfPath(dir) end
	end
	self.raw.paths = next(paths) and paths or nil
end

--- A directory which is gone says nothing. If it is still needed, the install fails anyway.
---@private
---@return boolean
function Lockfile:hasChangedPath()
	for relative, known in pairs(json.asObject(self.raw.paths) or {}) do
		const hash = hashOfPath(path.resolve(path.dirname(self.path), path.normalize(relative)))
		if hash and hash ~= known then return true end
	end
	return false
end

---@param hash string
function Lockfile:setManifestHash(hash)
	self.raw.manifestHash = hash
end

--- Whether lde.json, or that of a package with a `path`, asks for something else by now. What such a lockfile says must not be used.
---@param config lde.Lockfile.ManifestHashInput
---@return boolean
function Lockfile:isStale(config)
	if self:hasChangedPath() then return true end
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
