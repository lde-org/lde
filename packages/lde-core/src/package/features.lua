--- Feature flags: a manifest lists per-flag effects -- dependency aliases to enable and `<pkg>.<module>` names the flag claims. A claimed module is bundled only when a flag that claims it is on (files no flag names are always bundled); platform flags are always on.
---
--- `default` is not a flag: it names the package's own flags that `lde add` writes
--- into a new dependency entry and that a root build turns on. It never claims a
--- module or enables a dependency by itself.

const fs = require("fs")
const json = require("json")
const path = require("path")

const features = {}

const DEFAULT_FLAG = "default"

--- Every platform flag on every host: a `default` list may name another platform's
--- flag even though that flag is off here.
---@type table<string, true>
const PLATFORM_FLAG_NAMES = {
	windows = true,
	linux = true,
	macos = true,
	ios = true,
	web = true,
	bsd = true,
	unix = true,
}

--- Platform flag by jit.os. BSD is listed although no flag existed for it before, so a manifest gating on `bsd` can turn it on.
---@type table<string, string>
const OS_FLAGS = {
	Windows = "windows",
	Linux = "linux",
	OSX = "macos",
	BSD = "bsd"
}

---@class lde.Package.Config.FeatureDefinition
---@field deps string[]? # optional dependency aliases this flag enables
---@field modules string[]? # module paths below the module dir that this flag claims

---@alias lde.Package.Config.FeatureDeclarations table<string, string[]>

---@alias lde.Package.Config.FeatureDefinitions table<string, lde.Package.Config.FeatureDefinition>

---@type sea.Target?
local currentTarget = nil

--- Tell feature resolution which target is being built. `lde compile --target`
--- sets this beside the compiler target, so an Android APK does not enable the
--- host's `linux` dependencies.
---@param target sea.Target?
function features.setTarget(target)
	currentTarget = target
end

--- @param defs table<string, lde.Package.Config.FeatureDefinition>? # the package's own flags, when known
function features.platformFlags(defs)
	if currentTarget and currentTarget.ios then
		-- iOS is Darwin, but it is not macOS: jit.os stays "OSX" there, so a
		-- package that only names `macos` (AppKit, winit-macos) must not get
		-- that flag on an iOS target. The `ios` flag selects iOS-specific
		-- dependencies (winit-ios, ...); POSIX-only packages keep `unix`.
		return { "ios", "unix" }
	end

	-- A browser is no Unix: there are no processes, and files are in memory.
	if currentTarget and currentTarget.kind == "web" then return { "web" } end

	if currentTarget and currentTarget.android then
		-- Android runs Linux, but not every Linux dependency is an Android one:
		-- an X11 window backend is not. A package that names an `android` flag
		-- chooses its Android dependencies there and gets no Linux ones. A
		-- package that only knows `linux` -- POSIX file APIs, for example --
		-- gets that flag, because it is what runs on this kernel. Generic
		-- packages get neither, only the platform name and `unix`.
		if defs and defs.android == nil and defs.linux ~= nil then
			return { "linux", "unix" }
		end
		return { "android", "unix" }
	end

	local os = OS_FLAGS[jit.os]
	if not os then return {} end
	if os == "windows" then return { os } end
	return { os, "unix" }
end

---@param entry string
---@param packageName string?
local function isModuleName(entry, packageName)
	if not packageName then return false end
	local prefix = packageName .. "."
	return entry:sub(1, #prefix) == prefix and #entry > #prefix
end

--- A flag whose value is not a list is rejected rather than ignored: dropping it would silently ship files the package asked to exclude.
---@param declared table<string, any>?
---@param packageName string? # the declaring package, needed to read module names
---@return table<string, lde.Package.Config.FeatureDefinition>?
---@return string[]? defaults # the `default` list, validated against declared and platform flags
function features.parse(declared, packageName)
	if type(declared) ~= "table" then return nil end

	local defaults ---@type string[]?
	local rawDefaults = declared[DEFAULT_FLAG]
	if rawDefaults ~= nil then
		const where = "Feature 'default' in " .. (packageName or "the manifest")
		-- An empty list is fine: the package just has no defaults.
		if type(rawDefaults) ~= "table" or (rawDefaults[1] == nil and next(rawDefaults) ~= nil) then
			require("lde-core.error").raise(where
				.. " must be a list of feature flags, e.g. \"default\": [\"windows\", \"high\"]")
		end
		defaults = {}
		for _, flag in ipairs(rawDefaults --[[@as any[] ]]) do
			-- Naming the entry itself is meaningless, and a flag must exist as a
			-- declaration (or be a platform flag) or the list has a typo.
			if type(flag) ~= "string" or flag == DEFAULT_FLAG
				or (declared[flag] == nil and not PLATFORM_FLAG_NAMES[flag]) then
				require("lde-core.error").raise(where .. " names '" .. tostring(flag)
					.. "', which is not a declared feature flag or platform flag")
			end
			defaults[#defaults + 1] = flag
		end
	end

	---@type table<string, lde.Package.Config.FeatureDefinition>
	local normalized = {}
	for flag, def in pairs(declared) do
		if flag ~= DEFAULT_FLAG then
			if type(def) ~= "table" or def[1] == nil then
				require("lde-core.error").raise(
					"Feature '" .. tostring(flag) .. "' in " .. (packageName or "the manifest")
					.. " must be a list, e.g. \"" .. tostring(flag) .. "\": [\"dep\", \""
					.. (packageName or "package") .. ".some.module\"]"
				)
			end

			---@type lde.Package.Config.FeatureDefinition
			const split = {}
			for _, entry in ipairs(def) do
				if packageName and isModuleName(entry, packageName) then
					-- Offset is always in range: only reachable with a prefix.
					local modulePath = entry:sub(#packageName + 2):gsub("%.", "/")
					split.modules = split.modules or {}
					split.modules[#split.modules + 1] = modulePath
				else
					split.deps = split.deps or {}
					split.deps[#split.deps + 1] = entry
				end
			end
			normalized[flag] = split
		end
	end
	return normalized, defaults
end

---@param pkg lde.Package
---@return table<string, lde.Package.Config.FeatureDefinition>?
---@return string[]? defaults
function features.of(pkg)
	return features.parse(pkg:readConfig().features, pkg:getName())
end

---@param defs table<string, lde.Package.Config.FeatureDefinition>? # normalized, from parse()/of()
---@param requested string[]? # as the dependency entries declared them
function features.enabled(defs, requested)
	---@type lde.Package.Config.FeatureDefinition[]
	local on = {}
	if not defs then return on end

	---@param flags string[]
	local function turnOn(flags)
		for _, flag in ipairs(flags) do
			if flag ~= DEFAULT_FLAG then
				const def = defs[flag]
				if def then on[#on + 1] = def end
			end
		end
	end

	turnOn(features.platformFlags(defs))
	if requested then turnOn(requested) end

	return on
end

---@param defs table<string, lde.Package.Config.FeatureDefinition>? # normalized
---@param requested string[]?
function features.enabledDependencies(defs, requested)
	---@type table<string, true>
	const enabled = {}
	for _, def in ipairs(features.enabled(defs, requested)) do
		for _, alias in ipairs(def.deps or {}) do
			enabled[alias] = true
		end
	end
	return enabled
end

--- Sorted flags on for `build:feature(name)`: platform flags always, plus every requested flag even when undeclared (a build script may be the only thing gating on it).
---@param defs table<string, lde.Package.Config.FeatureDefinition>? # normalized, unused beyond presence
---@param requested string[]?
function features.enabledFlags(defs, requested)
	---@type string[], table<string, boolean>
	local flags, seen = {}, {}

	---@param flag string
	local function add(flag)
		if not seen[flag] then
			seen[flag] = true
			flags[#flags + 1] = flag
		end
	end

	for _, flag in ipairs(features.platformFlags(defs)) do add(flag) end
	for _, flag in ipairs(requested or {}) do
		if flag ~= DEFAULT_FLAG then add(flag) end
	end

	table.sort(flags)
	return flags
end

--- Folds a file path to the module name `require()` would resolve it as (`raw/windows.lua`, `raw/windows/init.lua` and `raw/windows.so` all give `raw/windows`).
---@param relativePath string
local function modulePathOf(relativePath)
	local modulePath = relativePath:gsub("\\", "/"):gsub("^%./", "")
	modulePath = modulePath:gsub("%.[^./]+$", "")
	modulePath = modulePath:gsub("/init$", "")
	return modulePath
end

--- A module named by any feature is claimed: it is dropped unless a flag that names it is on. Modules no feature names are left alone, so a manifest only lists its platform-specific files. Sorted, de-duplicated: the result goes into the lockfile, so an unstable list would churn it on every install.
---@param defs table<string, lde.Package.Config.FeatureDefinition>? # normalized
---@param requested string[]?
---@return string[]? excludes # nil when every claimed module is on
function features.excludes(defs, requested)
	if not defs then return nil end

	---@type table<string, true>
	local claimed = {}
	for _, def in ipairs(features.enabled(defs, requested)) do
		for _, modulePath in ipairs(def.modules or {}) do
			claimed[modulePath] = true
		end
	end

	local seen, list = {}, {}
	for _, def in pairs(defs) do
		for _, modulePath in ipairs(def.modules or {}) do
			if modulePath ~= "" and not claimed[modulePath] and not seen[modulePath] then
				seen[modulePath] = true
				list[#list + 1] = modulePath
			end
		end
	end
	if #list == 0 then return nil end
	table.sort(list)
	return list
end

---@param relativePath string # relative to the package's module dir; any separator
---@param excludes string[]?
---@return boolean
function features.isExcluded(relativePath, excludes)
	if not excludes or #excludes == 0 then return false end

	local modulePath = modulePathOf(relativePath)
	for _, excluded in ipairs(excludes) do
		if excluded == modulePath then return true end
	end
	return false
end

---@param relativePaths string[]

--- Fallback for a package built outside an install (`lde compile` on itself), where only the package's `default` list and platform flags are known; inside an install `Package:getFeatures` has the recorded flags.
---@param pkg lde.Package
---@return string[] flags
function features.ofPackage(pkg)
	const explicit = pkg.features
	if explicit then return explicit end
	const defs, defaults = features.of(pkg)
	return features.enabledFlags(defs, defaults)
end

--- An alias rather than a class so both `lde.Lockfile.Dependency` and a hand-built `{ exclude = {...} }` satisfy it.
---@alias lde.Package.FeatureLockEntry
--- | { features: string[]?, exclude: string[]? }
--- | lde.Lockfile.Dependency

--- Prefers the dependency's live manifest (symlinked next to its module dir); falls back to the locked list, the only reachable source for copied dependencies (build.lua) whose manifest is not under `target/`.
---@param modulesDir string
---@param alias string
---@param lockEntry lde.Package.FeatureLockEntry?
---@return string[]? excludes
function features.excludesFor(modulesDir, alias, lockEntry)
	const content = fs.read(path.join(modulesDir, alias, "..", "lde.json"))
	if content then
		const ok, decoded = pcall(json.decode, content)
		if ok and type(decoded) == "table" then
			local declared = require("lde-core.util.json").asObject(decoded.features)
			local name = type(decoded.name) == "string" and decoded.name or alias
			local defs = declared and features.parse(declared, name) or nil
			if defs then
				return features.excludes(defs, lockEntry?.features)
			end
		end
	end

	return lockEntry ? lockEntry.exclude : nil
end

---@param package lde.Package
---@param requested string[]? # extra flags for the package itself
---@return fun(alias: string): string[]?
function features.resolverFor(package, requested)
	local modulesDir = package:getModulesDir()
	const mainName = package:getName()
	local lockfile = package:readLockfile()
	const lockDeps = lockfile?.raw?.dependencies ?? {}
	const defs, defaults = features.of(package)
	-- The root has no dependent to name its flags, so its own `default` list is
	-- the baseline; an explicit list (bundle/compile options) still wins.
	const rootRequested = (requested and #requested > 0) ? requested : defaults
	const rootExcludes = features.excludes(defs, rootRequested)

	return function(alias)
		if alias == mainName then return rootExcludes end
		return features.excludesFor(modulesDir, alias, lockDeps[alias])
	end
end

return features
