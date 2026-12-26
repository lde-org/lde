--- Feature flags: which are on for a package, and what they turn on.
const path = require("path")

const json = require("lde-core.base.json")
const parse = require("lde-core.package.features.parse")
const platform = require("lde-core.package.features.platform")

const features = {}

---@param package lde.Package
---@return table<string, lde.FeatureDefinition>? definitions
---@return string[]? defaults
function features.of(package)
	return parse(package:readConfig().features, package:getName())
end

--- The flags which are on, sorted. One that was asked for counts even if the package does not declare it, as
--- its build script may know it.
---@param definitions table<string, lde.FeatureDefinition>?
---@param requested string[]?
---@return string[]
function features.enabledFlags(definitions, requested)
	const flags, seen = {}, {} ---@type string[], table<string, true>
	for _, list in ipairs({ platform.flags(definitions), requested or {} }) do
		for _, flag in ipairs(list) do
			if not seen[flag] and flag ~= "default" then
				seen[flag] = true
				flags[#flags + 1] = flag
			end
		end
	end
	table.sort(flags)
	return flags
end

--- The optional dependencies which are on.
---@param definitions table<string, lde.FeatureDefinition>?
---@param requested string[]?
---@return table<string, true>
function features.enabledDependencies(definitions, requested)
	const enabled = {} ---@type table<string, true>
	for _, flag in ipairs(definitions and features.enabledFlags(definitions, requested) or {}) do
		for _, alias in ipairs(definitions?.[flag]?.deps or {}) do enabled[alias] = true end
	end
	return enabled
end

--- The modules which only flags that are off have claimed. Sorted, as the lockfile keeps the list.
---@param definitions table<string, lde.FeatureDefinition>?
---@param requested string[]?
---@return string[]? # Nothing if all modules are on.
function features.excludes(definitions, requested)
	if not definitions then return nil end
	const isOn = {} ---@type table<string, true>
	for _, flag in ipairs(features.enabledFlags(definitions, requested)) do
		for _, module in ipairs(definitions[flag]?.modules or {}) do isOn[module] = true end
	end

	const list, seen = {}, {} ---@type string[], table<string, true>
	for _, definition in pairs(definitions) do
		for _, module in ipairs(definition.modules) do
			if not isOn[module] and not seen[module] then
				seen[module] = true
				list[#list + 1] = module
			end
		end
	end
	table.sort(list)
	return #list > 0 ? list : nil
end

--- `raw/windows.lua`, `raw/windows/init.lua` and `raw/windows.so` are all the module `raw/windows`.
---@param file string # Below the directory of the package.
---@param excludes string[]?
---@return boolean
function features.isExcluded(file, excludes)
	if not excludes then return false end
	const module = file:gsub("\\", "/"):gsub("^%./", ""):gsub("%.[^./]+$", ""):gsub("/init$", "")
	for _, excluded in ipairs(excludes) do
		if excluded == module then return true end
	end
	return false
end

--- The flags the install found for a package, or its own defaults.
---@param package lde.Package
---@return string[]
function features.ofPackage(package)
	if package.features then return package.features end
	const definitions, defaults = features.of(package)
	return features.enabledFlags(definitions, defaults)
end

--- What is left out of an installed dependency. Its manifest is beside its link in target/. A dependency which
--- was built has only a copy there, so for that the lockfile has the list.
---@param modulesDir string
---@param alias string
---@param locked lde.Dependency?
---@return string[]?
local function excludesOfDependency(modulesDir, alias, locked)
	const config = json.read(path.join(modulesDir, alias, "..", "lde.json"))
	const declared = config and json.asObject(config.features)
	if not config or not declared then return locked?.exclude end
	const name = config.name
	return features.excludes(parse(declared --[[@as lde.FeatureDeclarations]], type(name) == "string" and name or alias),
		locked?.features)
end

--- For a package and all that is installed for it.
---@param package lde.Package
---@param requested string[]? # Instead of the defaults of the package.
---@return fun(alias: string): string[]?
function features.resolverFor(package, requested)
	const modulesDir, name = package:getModulesDir(), package:getName()
	const locked = package:readLockfile()?.raw?.dependencies ?? {}
	const definitions, defaults = features.of(package)
	const ownExcludes = features.excludes(definitions, requested and #requested > 0 and requested or defaults)
	return function(alias)
		if alias == name then return ownExcludes end
		return excludesOfDependency(modulesDir, alias, locked[alias])
	end
end

return features
