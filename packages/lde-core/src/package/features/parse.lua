--- Reads "features" of lde.json: `"windows": ["winapi", "app.raw.windows"]` turns on a dependency, and claims
--- a module. "default" is no flag, but the list of those which a new dependency gets.
const errors = require("lde-core.base.error")
const platform = require("lde-core.package.features.platform")

const DEFAULT = "default"

---@alias lde.FeatureDeclarations table<string, string[]>

---@class lde.FeatureDefinition
---@field deps string[] # Optional dependencies it turns on.
---@field modules string[] # Paths below src/. Without the flag they are left out of a bundle.

---@param declared lde.FeatureDeclarations
---@param owner string
---@return string[]?
local function readDefaults(declared, owner)
	const list = declared[DEFAULT]
	if list == nil then return nil end
	if type(list) ~= "table" or list[1] == nil and next(list) ~= nil then
		errors.raise(("Feature 'default' in %s must be a list of feature flags, e.g. \"default\": [\"windows\", \"high\"]"):format(owner))
	end
	for _, flag in ipairs(list) do
		if type(flag) ~= "string" or flag == DEFAULT or declared[flag] == nil and not platform.NAMES[flag] then
			errors.raise(("Feature 'default' in %s names '%s', which is not a declared feature flag or platform flag"):format(
				owner, tostring(flag)))
		end
	end
	return list
end

--- A mistake raises an error: files would silently be left out, or not be.
---@param declared lde.FeatureDeclarations?
---@param packageName string
---@return table<string, lde.FeatureDefinition>? definitions
---@return string[]? defaults
local function parse(declared, packageName)
	if type(declared) ~= "table" then return nil end
	const defaults = readDefaults(declared, packageName)
	const modulePrefix = packageName .. "."
	const definitions = {} ---@type table<string, lde.FeatureDefinition>
	for flag, entries in pairs(declared) do
		if flag == DEFAULT then continue end
		if type(entries) ~= "table" or entries[1] == nil and next(entries) ~= nil then
			errors.raise(("Feature '%s' in %s must be a list, e.g. \"%s\": [\"dep\", \"%s.some.module\"]"):format(
				flag, packageName, flag, packageName))
		end
		const definition = { deps = {}, modules = {} } ---@type lde.FeatureDefinition
		for _, entry in ipairs(entries) do
			if #entry > #modulePrefix and entry:sub(1, #modulePrefix) == modulePrefix then
				table.insert(definition.modules, (entry:sub(#modulePrefix + 1):gsub("%.", "/")))
			else
				table.insert(definition.deps, entry)
			end
		end
		definitions[flag] = definition
	end
	return definitions, defaults
end

return parse
