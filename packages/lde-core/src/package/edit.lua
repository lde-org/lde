--- Changes the dependencies in lde.json, for `lde add`, `lde remove` and `lde update`. Everything else in the file
--- stays as it was written.
const fs = require("fs")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const jsonText = require("lde-core.base.json-text")
const Lockfile = require("lde-core.package.lockfile")

const edit = {}

---@alias lde.edit.List "dependencies" | "devDependencies"

---@param pkg lde.Package
---@param list lde.edit.List
---@param name string
---@return boolean
local function hasEntry(pkg, list, name)
	const config = pkg:readConfig()
	const entries = list == "dependencies" and config.dependencies or list ~= "dependencies" and config.devDependencies or {}
	return entries[name] ~= nil
end

const LISTS = { "dependencies", "devDependencies" } ---@type lde.edit.List[]

--- Changes lde.json. The lockfile stays valid for everything else, unless it was outdated before.
---@param pkg lde.Package
---@param name string
---@param pin lde.Dependency? # What the lockfile says about this dependency from now on.
---@param change fun(text: string): string # Of the text of lde.json.
local function rewrite(pkg, name, pin, change)
	const file, known = pkg:getConfigPath(), pkg:readLockfile()
	const isValid = known ~= nil and not known:isStale(pkg:readConfig())
	const text = fs.read(file)
	if not text then errors.raise("Could not read " .. file) end
	if not fs.write(file, change(text)) then errors.raise("Could not write " .. file) end
	pkg:reloadConfig()

	if not isValid and not pin then return end
	const lockfile = isValid and known or Lockfile.new(pkg:getLockfilePath(), {})
	-- What a directory needed may be gone with it. The next install notes those again which are still there.
	if not pin and lockfile:getDependency(name)?.path then lockfile.raw.paths = nil end
	json.setField(lockfile.raw.dependencies, name, pin)
	lockfile:setManifestHash(Lockfile.manifestHash(pkg:readConfig()))
	lockfile:save()
end

--- Adds a dependency, or replaces the entry which it has.
---@param pkg lde.Package
---@param list lde.edit.List
---@param name string
---@param entry lde.Dependency
---@param pin lde.Dependency? # What the lockfile says about it from now on.
function edit.setDependency(pkg, list, name, entry, pin)
	rewrite(pkg, name, pin, text -> jsonText.set(text, { list, name }, entry))
end

--- Removes it from the lockfile, so that the next install finds a new version.
---@param pkg lde.Package
---@param name string
function edit.forget(pkg, name) rewrite(pkg, name, nil, text -> text) end

--- Removes a dependency from every list it is in.
---@param pkg lde.Package
---@param name string
---@return lde.edit.List[] lists # Where it was.
function edit.removeDependency(pkg, name)
	const found = {} ---@type lde.edit.List[]
	for _, list in ipairs(LISTS) do
		if hasEntry(pkg, list, name) then found[#found + 1] = list end
	end
	if #found == 0 then return found end

	rewrite(pkg, name, nil, function(text)
		for _, list in ipairs(found) do text = jsonText.remove(text, { list, name }) end
		return text
	end)
	return found
end

--- Changes only the version of a dependency.
---@param pkg lde.Package
---@param name string
---@param version string
function edit.setVersion(pkg, name, version)
	for _, list in ipairs(LISTS) do
		if hasEntry(pkg, list, name) then
			return rewrite(pkg, name, nil, text -> jsonText.set(text, { list, name, "version" }, version))
		end
	end
end

return edit
