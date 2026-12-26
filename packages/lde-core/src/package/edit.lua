--- Changes the dependencies in lde.json, for `lde add`, `lde remove` and `lde update`. Everything else in the file
--- stays as it was written.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const jsonText = require("lde-core.base.json-text")
const Lockfile = require("lde-core.package.lockfile")

const edit = {}

---@alias lde.edit.List "dependencies" | "devDependencies"

const LISTS = { "dependencies", "devDependencies" } ---@type lde.edit.List[]

---@param pkg lde.Package
---@param change fun(text: string): string
local function rewrite(pkg, change)
	const file = pkg:getConfigPath()
	const text = fs.read(file)
	if not text then errors.raise("Could not read " .. file) end ---@cast text -nil
	if not fs.write(file, change(text)) then errors.raise("Could not write " .. file) end
	pkg:reloadConfig()
end

--- Makes the lockfile fit to an entry which has changed. Whatever it says about the others stays valid.
---@param pkg lde.Package
---@param lockfile lde.Lockfile
---@param name string
---@param pin lde.Dependency? # What the entry was resolved to, if that is known already.
local function repin(pkg, lockfile, name, pin)
	if not lockfile.raw.dependencies then json.setField(lockfile.raw, "dependencies", {}) end
	json.setField(lockfile.raw.dependencies, name, pin)
	lockfile:setManifestHash(Lockfile.manifestHash(pkg:readConfig()))
	lockfile:save()
end

---@param pkg lde.Package
local function forgetInstall(pkg)
	fs.delete(path.join(pkg:getModulesDir(), ".installed"))
end

--- Adds a dependency, or replaces the entry which it has.
---@param pkg lde.Package
---@param list lde.edit.List
---@param name string
---@param entry lde.Dependency
---@param pin lde.Dependency? # What the lockfile says about it from now on.
function edit.setDependency(pkg, list, name, entry, pin)
	rewrite(pkg, text -> jsonText.set(text, { list, name }, entry))
	repin(pkg, pkg:readLockfile() or Lockfile.new(pkg:getLockfilePath(), {}), name, pin)
	forgetInstall(pkg)
end

--- Removes a dependency from every list it is in.
---@param pkg lde.Package
---@param name string
---@return lde.edit.List[] lists # Where it was.
function edit.removeDependency(pkg, name)
	const config = pkg:readConfig()
	const found = {} ---@type lde.edit.List[]
	for _, list in ipairs(LISTS) do
		if config[list] and config[list][name] then found[#found + 1] = list end
	end
	if #found == 0 then return found end

	rewrite(pkg, function(text)
		for _, list in ipairs(found) do text = jsonText.remove(text, { list, name }) end
		return text
	end)
	const lockfile = pkg:readLockfile()
	if lockfile then repin(pkg, lockfile, name) end
	forgetInstall(pkg)
	return found
end

--- Changes only the version of a dependency. The lockfile is left to the caller.
---@param pkg lde.Package
---@param name string
---@param version string
function edit.setVersion(pkg, name, version)
	const config = pkg:readConfig()
	rewrite(pkg, function(text)
		for _, list in ipairs(LISTS) do
			if config[list] and config[list][name] then return jsonText.set(text, { list, name, "version" }, version) end
		end
		return text
	end)
end

return edit
