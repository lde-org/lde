const path = require("path")
const ansi = require("ansi")
const Package = require("lde-core.package")
const errors = require("lde-core.error")

const features = require("lde-core.package.features")

--- Shared with the resolver so `lde tree` can never disagree with an install.
---@param defs table<string, lde.Package.Config.FeatureDefinition>?
local function enabledOptionals(defs)
	return features.enabledDependencies(defs, nil)
end

--- Root lockfile entries flat-pin every alias and must win over a dep's own lockfile.
---@param info lde.Package.Config.Dependency
---@param locked table<string, lde.Lockfile.Dependency>
---@param name string
---@return lde.Package.Config.Dependency
local function mergeLocked(info, locked, name)
	const entry = locked[name]
	if not entry or info.path then return info end
	local merged = {}
	for k, v in pairs(info) do merged[k] = v end
	for k, v in pairs(entry) do
		if v ~= nil then merged[k] = v end
	end
	return merged
end

---@param pkg lde.Package
---@param locked table<string, lde.Lockfile.Dependency>
---@return table<string, lde.Package.Config.Dependency>
local function getMergedDeps(pkg, locked)
	local merged = {}
	for name, info in pairs(pkg:getDependencies()) do
		merged[name] = mergeLocked(info, locked, name)
	end
	return merged
end

--- Rocks deps have no lde.json, so they open with their rockspec.
---@param pkg lde.Package
---@param name string
---@param info lde.Package.Config.Dependency
---@return lde.Package? depPkg
---@return string? err
local function openDep(pkg, name, info)
	local depPath, err = pkg:getDependencyPath(name, info)
	if not depPath then return nil, err end
	return Package.open(depPath, info.rockspec)
end

--- Mark every alias on a root->target path for --why; `inChain` guards against cycles.
---@param pkg lde.Package
---@param target string
---@param locked table<string, lde.Lockfile.Dependency>
---@param chain string[]
---@param inChain table<string, true>
---@param relevant table<string, true>
local function collectRelevant(pkg, target, locked, chain, inChain, relevant)
	for name, info in pairs(getMergedDeps(pkg, locked)) do
		if name == target then
			for _, node in ipairs(chain) do relevant[node] = true end
			relevant[name] = true
		end
		if not inChain[name] then
			local depPkg = openDep(pkg, name, info)
			if depPkg then
				chain[#chain + 1] = name
				inChain[name] = true
				collectRelevant(depPkg, target, locked, chain, inChain, relevant)
				inChain[name] = nil
				chain[#chain] = nil
			end
		end
	end
end

---@param dependency lde.Package.Config.Dependency
---@return string
local function describe(dependency)
	if dependency.path then return dependency.path end
	const place = dependency.luarocks and "luarocks"
		or (dependency.git or dependency.archive or ""):gsub("^https?://", ""):gsub("%.git$", "")
	return (dependency.version and dependency.version .. "  " or "") .. place
end

---@param args clap.Args
local function tree(args)
	local whyName = args:option("why")

	local pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	local rootName = pkg:getName()

	const lockfile = pkg:readLockfile()
	local locked = {}
	if lockfile and not lockfile:isStale(pkg:readConfig()) then
		locked = lockfile.raw.dependencies or {}
	end

	---@type table<string, true>?
	local relevant
	if whyName and whyName ~= rootName then
		relevant = { [rootName] = true }
		collectRelevant(pkg, whyName, locked, { rootName }, { [rootName] = true }, relevant)
		if not relevant[whyName] then
			errors.raise("'" .. whyName .. "' is not a dependency of " .. rootName, {
				hint = "Run `lde sync` first: transitive dependencies are resolved from the lockfile.",
			})
		end
	end

	---@param pkg lde.Package
	---@param displayName string? # the require alias for dep nodes (nil for the root)
	---@param cfg lde.Package.Config.Dependency?
	---@param depth number
	---@param prefix string
	---@param isLast boolean
	---@param inChain table<string, boolean?> # directories from the root to here
	local function printTree(pkg, displayName, cfg, depth, prefix, isLast, inChain)
		local connector = depth == 0 ? "" : isLast ? "└── " : "├── "
		local name = displayName or pkg:getName()
		-- With --why, what is not on the way to it is gray.
		local rendered = relevant and not relevant[name] and ansi.colorize("gray", name) or name
		print(prefix .. ansi.colorize("gray", connector) .. rendered .. (cfg and "  " .. ansi.colorize("gray", describe(cfg)) or ""))

		local childPrefix = depth == 0 ? "" : prefix .. (isLast ? "    " : "│   ")

		local deps = {} ---@type { name: string, info: lde.Package.Config.Dependency }[]
		for depName, info in pairs(getMergedDeps(pkg, locked)) do
			deps[#deps + 1] = { name = depName, info = info }
		end
		table.sort(deps, |a, b| -> a.name < b.name)

		const enabled = enabledOptionals(features.of(pkg))

		---@param last boolean
		---@param name string
		---@param why string
		local function leaf(last, name, why)
			print(childPrefix .. ansi.colorize("gray", last and "└── " or "├── ") .. name .. "  " .. ansi.colorize("gray", why))
		end

		for i, dep in ipairs(deps) do
			const last = i == #deps
			local info = dep.info

			if info.optional and not enabled[dep.name] then
				leaf(last, dep.name, "optional, not used on " .. jit.os)
			else
				local depPkg, derr = openDep(pkg, dep.name, info)
				if not depPkg then
					leaf(last, ansi.colorize("red", dep.name), derr or "not installed, run `lde sync`")
				elseif inChain[path.normalize(depPkg:getDir())] then
					leaf(last, dep.name, "depends on itself, shown above")
				else
					const dir = path.normalize(depPkg:getDir())
					inChain[dir] = true
					printTree(depPkg, dep.name, info, depth + 1, childPrefix, last, inChain)
					inChain[dir] = nil
				end
			end
		end
	end

	printTree(pkg, nil, nil, 0, "", true, { [path.normalize(pkg:getDir())] = true })
end

return tree
