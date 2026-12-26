--- Moves dependencies to newer versions. What is new gets installed by the next install.
const git = require("lde-core.install.update.git")
const registry = require("lde-core.install.update.registry")
const rock = require("lde-core.install.update.rock")

--- What became of a dependency.
---@class lde.install.Update
---@field isUpdated boolean
---@field message string # From where to where, or why not.

---@param package lde.Package
---@param name string
---@param entry lde.Dependency
---@return boolean isUpdated
---@return string message
local function updateOne(package, name, entry)
	if entry.luarocks then return rock(package, name, entry) end
	if entry.version then return registry(package, name, entry) end
	if entry.git then return git(package, name, entry) end
	return false, "skipped (path dependency)"
end

---@param package lde.Package
---@param dependencies table<string, lde.Dependency>
---@return table<string, lde.install.Update>
local function update(package, dependencies)
	const results = {} ---@type table<string, lde.install.Update>
	for name, entry in pairs(dependencies) do
		const isUpdated, message = updateOne(package, name, entry)
		results[name] = { isUpdated = isUpdated, message = message }
	end
	return results
end

return update
